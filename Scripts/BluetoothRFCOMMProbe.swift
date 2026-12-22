import Foundation
import IOBluetooth

final class RFCOMMProbeDelegate: NSObject, IOBluetoothRFCOMMChannelDelegate {
    var finished = false
    var result: IOReturn = kIOReturnError

    func rfcommChannelOpenComplete(
        _ rfcommChannel: IOBluetoothRFCOMMChannel!,
        status error: IOReturn
    ) {
        result = error
        finished = true
        print("RFCOMM open status=\(error), isOpen=\(rfcommChannel.isOpen()), MTU=\(rfcommChannel.getMTU())")
        if rfcommChannel.isOpen() {
            _ = rfcommChannel.close()
        }
    }

    func rfcommChannelClosed(_ rfcommChannel: IOBluetoothRFCOMMChannel!) {
        print("RFCOMM closed")
    }
}

guard CommandLine.arguments.count == 3,
      let device = IOBluetoothDevice(addressString: CommandLine.arguments[1]),
      let channelID = BluetoothRFCOMMChannelID(CommandLine.arguments[2]) else {
    fputs("usage: BluetoothRFCOMMProbe AA:BB:CC:DD:EE:FF CHANNEL_ID\n", stderr)
    exit(2)
}

let delegate = RFCOMMProbeDelegate()
var channel: IOBluetoothRFCOMMChannel?
let result = device.openRFCOMMChannelAsync(
    &channel,
    withChannelID: channelID,
    delegate: delegate
)
print("openRFCOMMChannelAsync result=\(result)")
let deadline = Date().addingTimeInterval(30)
while !delegate.finished && Date() < deadline {
    RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.1))
}
if !delegate.finished {
    print("RFCOMM timeout after 30 seconds")
    exit(1)
}
if delegate.result != kIOReturnSuccess {
    exit(1)
}
