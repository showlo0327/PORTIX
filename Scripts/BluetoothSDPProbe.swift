import Foundation
import IOBluetooth

final class ProbeDelegate: NSObject, IOBluetoothDeviceAsyncCallbacks {
    var completed = false

    func remoteNameRequestComplete(_ device: IOBluetoothDevice?, status: IOReturn) {
        print("remoteName status=\(status)")
    }

    func connectionComplete(_ device: IOBluetoothDevice?, status: IOReturn) {
        print("connection status=\(status)")
    }

    func sdpQueryComplete(_ device: IOBluetoothDevice?, status: IOReturn) {
        completed = true
        print("sdp status=\(status)")
        if let device {
            let services = device.services as? [IOBluetoothSDPServiceRecord] ?? []
            print("services=\(services.count)")
            for record in services {
                var channel: BluetoothRFCOMMChannelID = 0
                let result = record.getRFCOMMChannelID(&channel)
                let name = record.getServiceName() ?? ""
                if result == kIOReturnSuccess {
                    print("rfcomm channel=\(channel) name=\(name)")
                }
            }
            let spp = IOBluetoothSDPUUID.uuid16(0x1101)!
            if let record = device.getServiceRecord(for: spp) {
                var channel: BluetoothRFCOMMChannelID = 0
                let result = record.getRFCOMMChannelID(&channel)
                print("SPP record found, getRFCOMMChannelID=\(result), channel=\(channel)")
            } else {
                print("SPP record not found")
            }
        }
    }
}

guard CommandLine.arguments.count == 2,
      let device = IOBluetoothDevice(addressString: CommandLine.arguments[1]) else {
    fputs("usage: BluetoothSDPProbe AA:BB:CC:DD:EE:FF\n", stderr)
    exit(2)
}

let delegate = ProbeDelegate()
let result = device.performSDPQuery(delegate)
print("performSDPQuery result=\(result)")
let deadline = Date().addingTimeInterval(30)
while !delegate.completed && Date() < deadline {
    RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.1))
}
if !delegate.completed {
    print("SDP timeout after 30 seconds")
    exit(1)
}
