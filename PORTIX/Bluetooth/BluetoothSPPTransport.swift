import Foundation
import IOBluetooth

final class BluetoothSPPTransport: NSObject, ConsoleTransport, IOBluetoothDeviceAsyncCallbacks {
    var eventHandler: ((TransportEvent) -> Void)?

    private let lock = NSLock()
    private let ioQueue = DispatchQueue(label: "com.portix.rfcomm.io", qos: .userInitiated)
    private var channel: IOBluetoothRFCOMMChannel?
    private var device: IOBluetoothDevice?
    private var timeoutWorkItem: DispatchWorkItem?
    private var sdpFallbackWorkItem: DispatchWorkItem?
    private var operationID = UUID()
    private var currentState: SPPConnectionState = .disconnected
    private var pendingChannelID: UInt8?

    deinit {
        timeoutWorkItem?.cancel()
        sdpFallbackWorkItem?.cancel()
        disconnect()
    }

    func connect(to target: TransportTarget) {
        guard case .bluetoothSPP(let address, _) = target else { return }
        guard let normalizedAddress = BluetoothAddress.normalize(address) else {
            transition(.failed("蓝牙地址格式无效：\(address)"))
            return
        }
        disconnect(notifyState: false)

        guard let host = IOBluetoothHostController.default(),
              host.powerState == kBluetoothHCIPowerStateON else {
            transition(.failed("蓝牙未开启。请在系统设置中打开蓝牙。"))
            return
        }
        guard let device = IOBluetoothDevice(addressString: normalizedAddress) else {
            transition(.failed("找不到设备 \(normalizedAddress)。"))
            return
        }

        let id = UUID()
        lock.lock()
        operationID = id
        self.device = device
        pendingChannelID = nil
        lock.unlock()

        transition(.resolvingSDP)
        scheduleTimeout(for: id, seconds: 18)
        scheduleSDPCompatibilityFallback(for: id, seconds: 4)

        guard let sppUUID = IOBluetoothSDPUUID.uuid16(0x1101) else {
            finishWithFailure("无法创建 SPP 服务 UUID。", operation: id)
            return
        }
        let result = device.performSDPQuery(self, uuids: [sppUUID])
        guard result == kIOReturnSuccess else {
            attemptCompatibilityFallback(on: device, operation: id)
            return
        }
    }

    func disconnect() {
        disconnect(notifyState: true)
    }

    private func disconnect(notifyState: Bool) {
        lock.lock()
        operationID = UUID()
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        sdpFallbackWorkItem?.cancel()
        sdpFallbackWorkItem = nil
        let currentChannel = channel
        channel = nil
        device = nil
        pendingChannelID = nil
        lock.unlock()

        if let currentChannel {
            if notifyState { transition(.disconnecting) }
            currentChannel.setDelegate(nil)
            ioQueue.sync {
                _ = currentChannel.close()
            }
        }
        if notifyState {
            transition(.disconnected)
        } else {
            currentState = .disconnected
        }
    }

    @discardableResult
    func send(_ data: Data) -> Bool {
        guard !data.isEmpty else { return true }
        lock.lock()
        let currentChannel = channel
        let connected = currentState.isConnected
        let id = operationID
        lock.unlock()
        guard connected, let currentChannel, currentChannel.isOpen() else {
            return false
        }

        let mtu = max(1, Int(currentChannel.getMTU()))
        ioQueue.async { [weak self] in
            guard let self else { return }
            var offset = 0
            while offset < data.count {
                let end = min(offset + mtu, data.count)
                let chunk = data.subdata(in: offset..<end)
                var success = false
                chunk.withUnsafeBytes { rawBuffer in
                    guard let baseAddress = rawBuffer.baseAddress else { return }
                    let result = currentChannel.writeSync(
                        UnsafeMutableRawPointer(mutating: baseAddress),
                        length: UInt16(chunk.count)
                    )
                    success = result == kIOReturnSuccess
                }
                guard success else {
                    self.finishWithFailure("RFCOMM 写入失败，连接可能已中断。", operation: id)
                    return
                }
                self.eventHandler?(.sent(chunk, Date()))
                offset = end
            }
        }
        return true
    }

    private func scheduleTimeout(for id: UUID, seconds: Double) {
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let isCurrent = self.operationID == id
            self.lock.unlock()
            guard isCurrent else { return }
            self.finishWithFailure("连接超时。请确认 WF610Pro 已上电、在范围内且未被其他设备占用。", operation: id)
        }
        lock.lock()
        timeoutWorkItem?.cancel()
        timeoutWorkItem = work
        lock.unlock()
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func cancelTimeout() {
        lock.lock()
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        sdpFallbackWorkItem?.cancel()
        sdpFallbackWorkItem = nil
        lock.unlock()
    }

    private func scheduleSDPCompatibilityFallback(for id: UUID, seconds: Double) {
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let isCurrent = self.operationID == id
            let device = self.device
            self.lock.unlock()
            guard isCurrent, let device else { return }
            self.attemptCompatibilityFallback(on: device, operation: id)
        }
        lock.lock()
        sdpFallbackWorkItem?.cancel()
        sdpFallbackWorkItem = work
        lock.unlock()
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func attemptCompatibilityFallback(on device: IOBluetoothDevice, operation id: UUID) {
        // WF610Pro may stop answering SDP while its standard SPP RFCOMM server on
        // channel 1 remains reachable. This is a verified fallback, never a
        // substitute for checking rfcommChannelOpenComplete and isOpen().
        openRFCOMM(on: device, channelID: 1, operation: id, compatibilityFallback: true)
    }

    private func openRFCOMM(
        on device: IOBluetoothDevice,
        channelID: UInt8,
        operation id: UUID,
        compatibilityFallback: Bool
    ) {
        lock.lock()
        guard operationID == id, channel == nil, pendingChannelID == nil else {
            lock.unlock()
            return
        }
        pendingChannelID = channelID
        lock.unlock()

        transition(.openingRFCOMM(
            channelID: channelID,
            compatibilityFallback: compatibilityFallback
        ))
        var rfcomm: IOBluetoothRFCOMMChannel?
        let result = device.openRFCOMMChannelAsync(
            &rfcomm,
            withChannelID: channelID,
            delegate: self
        )
        guard result == kIOReturnSuccess, let rfcomm else {
            let prefix = compatibilityFallback ? "SDP 未响应，兼容 " : ""
            finishWithFailure(
                "\(prefix)无法打开 RFCOMM 通道 \(channelID)（错误码 \(result)）。",
                operation: id
            )
            return
        }
        lock.lock()
        if operationID == id {
            channel = rfcomm
        } else {
            lock.unlock()
            rfcomm.setDelegate(nil)
            _ = rfcomm.close()
            return
        }
        lock.unlock()
    }

    private func finishWithFailure(_ message: String, operation id: UUID?) {
        lock.lock()
        if let id, operationID != id {
            lock.unlock()
            return
        }
        operationID = UUID()
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        sdpFallbackWorkItem?.cancel()
        sdpFallbackWorkItem = nil
        let staleChannel = channel
        channel = nil
        device = nil
        pendingChannelID = nil
        lock.unlock()

        if let staleChannel {
            staleChannel.setDelegate(nil)
            DispatchQueue.global(qos: .utility).async {
                _ = staleChannel.close()
            }
        }
        transition(.failed(message))
    }

    private func transition(_ state: SPPConnectionState) {
        lock.lock()
        currentState = state
        lock.unlock()
        if Thread.isMainThread {
            eventHandler?(.stateChanged(state))
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.eventHandler?(.stateChanged(state))
            }
        }
    }

    private func isCurrent(operation id: UUID, device: IOBluetoothDevice) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return operationID == id && self.device === device
    }

    private func resolveRFCOMMChannel(on device: IOBluetoothDevice) -> UInt8? {
        let sppUUID = IOBluetoothSDPUUID.uuid16(0x1101)
        if let sppUUID,
           let record = device.getServiceRecord(for: sppUUID),
           let channelID = channelID(from: record) {
            return channelID
        }

        let records = (device.services as? [IOBluetoothSDPServiceRecord]) ?? []
        let namedRecords = records.filter { record in
            let name = record.getServiceName()?.lowercased() ?? ""
            return name.contains("serial") || name.contains("spp") || name.contains("rfcomm")
        }
        for record in namedRecords {
            if let channelID = channelID(from: record) { return channelID }
        }

        let candidates = records.compactMap(channelID(from:))
        return candidates.count == 1 ? candidates[0] : nil
    }

    private func channelID(from record: IOBluetoothSDPServiceRecord) -> UInt8? {
        var id: BluetoothRFCOMMChannelID = 0
        let result = record.getRFCOMMChannelID(&id)
        return result == kIOReturnSuccess ? id : nil
    }
}

extension BluetoothSPPTransport: IOBluetoothRFCOMMChannelDelegate {
    nonisolated func remoteNameRequestComplete(
        _ device: IOBluetoothDevice!,
        status: IOReturn
    ) {
        // Not used: IOBluetoothDeviceInquiry performs remote name discovery.
    }

    nonisolated func connectionComplete(
        _ device: IOBluetoothDevice!,
        status: IOReturn
    ) {
        // Not used: openRFCOMMChannelAsync reports completion through its RFCOMM delegate.
    }

    nonisolated func sdpQueryComplete(_ device: IOBluetoothDevice!, status: IOReturn) {
        lock.lock()
        let id = operationID
        let sameDevice = self.device === device
        let alreadyOpening = channel != nil || pendingChannelID != nil
        lock.unlock()
        guard sameDevice, isCurrent(operation: id, device: device), !alreadyOpening else { return }
        guard status == kIOReturnSuccess else {
            attemptCompatibilityFallback(on: device, operation: id)
            return
        }
        guard let channelID = resolveRFCOMMChannel(on: device) else {
            attemptCompatibilityFallback(on: device, operation: id)
            return
        }

        lock.lock()
        sdpFallbackWorkItem?.cancel()
        sdpFallbackWorkItem = nil
        lock.unlock()
        openRFCOMM(
            on: device,
            channelID: channelID,
            operation: id,
            compatibilityFallback: false
        )
    }

    nonisolated func rfcommChannelOpenComplete(
        _ rfcommChannel: IOBluetoothRFCOMMChannel!,
        status error: IOReturn
    ) {
        lock.lock()
        let id = operationID
        let isSameChannel = channel === rfcommChannel
        let channelID = pendingChannelID ?? rfcommChannel.getID()
        let usedFallback: Bool
        if case .openingRFCOMM(_, let compatibilityFallback) = currentState {
            usedFallback = compatibilityFallback
        } else {
            usedFallback = false
        }
        lock.unlock()
        guard isSameChannel else { return }
        guard error == kIOReturnSuccess, rfcommChannel.isOpen() else {
            let prefix = usedFallback ? "SDP 未响应，兼容 RFCOMM 通道 \(channelID) 打开失败" : "RFCOMM 通道打开失败"
            finishWithFailure("\(prefix)（错误码 \(error)）。", operation: id)
            return
        }
        cancelTimeout()
        let mtu = Int(rfcommChannel.getMTU())
        transition(.connected(
            channelID: channelID,
            mtu: mtu,
            compatibilityFallback: usedFallback
        ))
    }

    nonisolated func rfcommChannelData(
        _ rfcommChannel: IOBluetoothRFCOMMChannel!,
        data dataPointer: UnsafeMutableRawPointer!,
        length dataLength: Int
    ) {
        lock.lock()
        let isSameChannel = channel === rfcommChannel
        lock.unlock()
        guard isSameChannel, let dataPointer, dataLength > 0 else { return }
        let data = Data(bytes: dataPointer, count: dataLength)
        eventHandler?(.received(data, Date()))
    }

    nonisolated func rfcommChannelClosed(_ rfcommChannel: IOBluetoothRFCOMMChannel!) {
        lock.lock()
        let isSameChannel = channel === rfcommChannel
        var wasConnected = false
        var wasConnecting = false
        if isSameChannel {
            wasConnected = currentState.isConnected
            if case .openingRFCOMM = currentState { wasConnecting = true }
        }
        if isSameChannel {
            channel = nil
            device = nil
            pendingChannelID = nil
            timeoutWorkItem?.cancel()
            timeoutWorkItem = nil
            sdpFallbackWorkItem?.cancel()
            sdpFallbackWorkItem = nil
        }
        lock.unlock()
        guard isSameChannel else { return }
        if wasConnected || wasConnecting {
            transition(.failed("RFCOMM 通道已意外断开，请检查设备状态后重新连接。"))
        } else {
            transition(.disconnected)
        }
    }

    nonisolated func rfcommChannelWriteComplete(
        _ rfcommChannel: IOBluetoothRFCOMMChannel!,
        refcon: UnsafeMutableRawPointer!,
        status error: IOReturn
    ) {
        if error != kIOReturnSuccess {
            finishWithFailure("RFCOMM 发送回调失败（错误码 \(error)）。", operation: nil)
        }
    }

    nonisolated func rfcommChannelQueueSpaceAvailable(_ rfcommChannel: IOBluetoothRFCOMMChannel!) {
        // writeSync is isolated on ioQueue, so no additional queue pacing is required.
    }
}
