import AppKit
import Foundation
import IOBluetooth
import IOBluetoothUI

@MainActor
final class BluetoothBrowser: NSObject, ObservableObject {
    @Published private(set) var peers: [BluetoothPeer] = []
    @Published private(set) var isScanning = false
    @Published private(set) var pairingRequest: PairingRequest?
    @Published private(set) var pairingStatus: String?
    @Published private(set) var lastSystemSelectedAddress: String?
    @Published var errorMessage: String?

    private var inquiry: IOBluetoothDeviceInquiry?
    private var pair: IOBluetoothDevicePair?
    private var pendingPairAddress: String?
    private var systemSelectorController: IOBluetoothDeviceSelectorController?
    private var systemSelectorCompletion: ((String?) -> Void)?

    override init() {
        super.init()
    }

    func refreshPairedDevices() {
        let paired = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        paired.forEach { merge($0, paired: true) }
    }

    func startScan() {
        guard !isScanning else { return }
        errorMessage = nil

        guard let host = IOBluetoothHostController.default() else {
            errorMessage = "这台 Mac 没有可用的蓝牙控制器。"
            return
        }
        guard host.powerState == kBluetoothHCIPowerStateON else {
            errorMessage = "蓝牙未开启。请在系统设置中打开蓝牙后重试。"
            return
        }

        refreshPairedDevices()
        let inquiry = IOBluetoothDeviceInquiry(delegate: self)
        inquiry?.inquiryLength = 12
        inquiry?.updateNewDeviceNames = true
        let result = inquiry?.start() ?? kIOReturnError
        guard result == kIOReturnSuccess else {
            errorMessage = "无法开始经典蓝牙扫描（错误码 \(result)）。请确认已授予蓝牙权限。"
            return
        }
        self.inquiry = inquiry
        isScanning = true
    }

    func stopScan() {
        guard isScanning else { return }
        _ = inquiry?.stop()
        isScanning = false
    }

    func toggleScan() {
        isScanning ? stopScan() : startScan()
    }

    /// Presents Apple's standard Classic Bluetooth device selector.
    /// Do not pre-filter by the SPP UUID here: some WF610Pro-compatible
    /// adapters do not answer SDP queries but still accept RFCOMM Channel 1.
    /// SPP/RFCOMM availability is validated by the real connection attempt.
    func presentSystemDeviceSelector(
        in window: NSWindow,
        completion: @escaping (String?) -> Void
    ) {
        guard systemSelectorController == nil else { return }
        stopScan()
        errorMessage = nil
        lastSystemSelectedAddress = nil
        guard let controller = IOBluetoothDeviceSelectorController.deviceSelector() else {
            errorMessage = "无法打开蓝牙适配器选择器。"
            completion(nil)
            return
        }
        controller.setTitle("连接蓝牙适配器")
        controller.setDescriptionText("请选择蓝牙串口适配器。连接时将验证 SPP / RFCOMM 通道。")
        controller.setPrompt("连接适配器")

        systemSelectorController = controller
        systemSelectorCompletion = completion
        let result = controller.beginSheetModal(
            for: window,
            modalDelegate: self,
            didEnd: #selector(systemSelectorSheetDidEnd(_:returnCode:contextInfo:)),
            contextInfo: nil
        )
        guard result == kIOReturnSuccess else {
            systemSelectorController = nil
            systemSelectorCompletion = nil
            errorMessage = "无法显示系统蓝牙适配器选择器（错误码 \(result)）。"
            completion(nil)
            return
        }
    }

    @objc
    private func systemSelectorSheetDidEnd(
        _ controller: IOBluetoothDeviceSelectorController,
        returnCode: Int,
        contextInfo: UnsafeMutableRawPointer?
    ) {
        let completion = systemSelectorCompletion
        systemSelectorController = nil
        systemSelectorCompletion = nil

        guard returnCode == kIOBluetoothUISuccess else {
            if returnCode != kIOBluetoothUIUserCanceledErr {
                errorMessage = "系统设备选择器返回错误：\(returnCode)"
            }
            completion?(nil)
            return
        }
        let selected = (controller.getResults() as? [IOBluetoothDevice]) ?? []
        for device in selected {
            merge(device, paired: device.isPaired(), fromSelector: true)
            lastSystemSelectedAddress = BluetoothAddress.normalize(device.addressString)
                ?? device.addressString.uppercased()
        }
        completion?(lastSystemSelectedAddress)
    }

    func pair(address: String) {
        guard let device = IOBluetoothDevice(addressString: address) else {
            errorMessage = "找不到地址为 \(address) 的蓝牙设备。"
            return
        }
        stopScan()
        cancelPairing()
        guard let pair = IOBluetoothDevicePair(device: device) else {
            errorMessage = "无法创建配对请求。"
            return
        }
        pair.delegate = self
        self.pair = pair
        pendingPairAddress = address
        pairingStatus = "正在准备配对…"
        let result = pair.start()
        if result != kIOReturnSuccess {
            self.pair = nil
            pendingPairAddress = nil
            pairingStatus = nil
            errorMessage = "无法发起配对（错误码 \(result)）。"
        }
    }

    func cancelPairing() {
        pair?.stop()
        pair = nil
        pendingPairAddress = nil
        pairingRequest = nil
        pairingStatus = nil
    }

    func replyPIN(_ pin: String) {
        guard let pair else { return }
        let bytes = Array(pin.utf8.prefix(16))
        guard !bytes.isEmpty else { return }
        var code = BluetoothPINCode()
        withUnsafeMutableBytes(of: &code) { buffer in
            for (index, byte) in bytes.enumerated() {
                buffer[index] = byte
            }
        }
        pair.replyPINCode(bytes.count, pinCode: &code)
        pairingRequest = nil
        pairingStatus = "已发送 PIN，等待设备确认…"
    }

    func replyUserConfirmation(_ confirmed: Bool) {
        pair?.replyUserConfirmation(confirmed)
        pairingRequest = nil
        pairingStatus = confirmed ? "正在完成安全配对…" : "已拒绝配对。"
    }

    private func merge(
        _ device: IOBluetoothDevice,
        paired: Bool? = nil,
        discovered: Bool = false,
        fromSelector: Bool = false
    ) {
        let address = BluetoothAddress.normalize(device.addressString)
            ?? device.addressString.uppercased()
        guard !address.isEmpty else { return }
        let name = (device.name?.isEmpty == false)
            ? device.name!
            : (device.nameOrAddress ?? address)
        let peer = BluetoothPeer(
            address: address,
            name: name,
            isPaired: paired ?? device.isPaired(),
            rssi: nil,
            isFromSystemSelector: fromSelector,
            isDiscoveredInScan: discovered
        )
        if let index = peers.firstIndex(where: { $0.address == address }) {
            peers[index].name = name
            peers[index].isPaired = peer.isPaired
            peers[index].isFromSystemSelector = peers[index].isFromSystemSelector || fromSelector
            peers[index].isDiscoveredInScan = peers[index].isDiscoveredInScan || discovered
        } else {
            peers.append(peer)
        }
        peers.sort {
            if $0.isPaired != $1.isPaired { return $0.isPaired && !$1.isPaired }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }
}

extension BluetoothBrowser: IOBluetoothDeviceInquiryDelegate {
    nonisolated func deviceInquiryStarted(_ sender: IOBluetoothDeviceInquiry!) {
        Task { @MainActor [weak self] in
            self?.isScanning = true
        }
    }

    nonisolated func deviceInquiryDeviceFound(
        _ sender: IOBluetoothDeviceInquiry!,
        device: IOBluetoothDevice!
    ) {
        guard let device else { return }
        Task { @MainActor [weak self] in
            self?.merge(device, paired: device.isPaired(), discovered: true)
        }
    }

    nonisolated func deviceInquiryDeviceNameUpdated(
        _ sender: IOBluetoothDeviceInquiry!,
        device: IOBluetoothDevice!,
        devicesRemaining: UInt32
    ) {
        guard let device else { return }
        Task { @MainActor [weak self] in
            self?.merge(device, paired: device.isPaired(), discovered: true)
        }
    }

    nonisolated func deviceInquiryComplete(
        _ sender: IOBluetoothDeviceInquiry!,
        error: IOReturn,
        aborted: Bool
    ) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isScanning = false
            let foundAny = self.peers.contains(where: \.isDiscoveredInScan)
            if !aborted && error != kIOReturnSuccess && !foundAny {
                self.errorMessage = "蓝牙设备扫描结束，但返回错误码 \(error)。"
            } else if !aborted && error != kIOReturnSuccess {
                self.errorMessage = nil
            }
        }
    }
}

extension BluetoothBrowser: IOBluetoothDevicePairDelegate {
    nonisolated func devicePairingStarted(_ sender: Any!) {
        Task { @MainActor [weak self] in self?.pairingStatus = "已开始配对…" }
    }

    nonisolated func devicePairingConnecting(_ sender: Any!) {
        Task { @MainActor [weak self] in self?.pairingStatus = "正在建立蓝牙连接…" }
    }

    nonisolated func devicePairingConnected(_ sender: Any!) {
        Task { @MainActor [weak self] in self?.pairingStatus = "已建立链路，等待认证…" }
    }

    nonisolated func devicePairingPINCodeRequest(_ sender: Any!) {
        Task { @MainActor [weak self] in
            guard let self, let address = self.pendingPairAddress else { return }
            let name = self.peers.first(where: { $0.address == address })?.name ?? address
            self.pairingStatus = "设备要求输入 PIN"
            self.pairingRequest = PairingRequest(address: address, deviceName: name, kind: .pin)
        }
    }

    nonisolated func devicePairingUserConfirmationRequest(
        _ sender: Any!,
        numericValue: BluetoothNumericValue
    ) {
        Task { @MainActor [weak self] in
            guard let self, let address = self.pendingPairAddress else { return }
            let name = self.peers.first(where: { $0.address == address })?.name ?? address
            self.pairingStatus = "请核对设备上的配对码"
            self.pairingRequest = PairingRequest(
                address: address,
                deviceName: name,
                kind: .numericComparison(UInt32(numericValue))
            )
        }
    }

    nonisolated func devicePairingUserPasskeyNotification(
        _ sender: Any!,
        passkey: BluetoothPasskey
    ) {
        Task { @MainActor [weak self] in
            guard let self, let address = self.pendingPairAddress else { return }
            let name = self.peers.first(where: { $0.address == address })?.name ?? address
            self.pairingStatus = "请在设备上输入显示的配对码"
            self.pairingRequest = PairingRequest(
                address: address,
                deviceName: name,
                kind: .passkey(UInt32(passkey))
            )
        }
    }

    nonisolated func devicePairingFinished(_ sender: Any!, error: IOReturn) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.pair = nil
            self.pairingRequest = nil
            self.pendingPairAddress = nil
            if error == kIOReturnSuccess {
                self.pairingStatus = "配对完成"
                self.refreshPairedDevices()
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(3))
                    if self?.pair == nil { self?.pairingStatus = nil }
                }
            } else {
                self.pairingStatus = nil
                self.errorMessage = "配对失败（错误码 \(error)）。可尝试通过系统蓝牙设置完成配对。"
            }
        }
    }
}
