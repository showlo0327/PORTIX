import Foundation

enum TransportTarget: Equatable {
    case bluetoothSPP(address: String, name: String)
}

enum TransportEvent {
    case stateChanged(SPPConnectionState)
    case received(Data, Date)
    case sent(Data, Date)
}

/// Shared byte-stream boundary for the terminal, logger, and future transports.
/// SSH can be added later without changing device management or terminal views.
protocol ConsoleTransport: AnyObject {
    var eventHandler: ((TransportEvent) -> Void)? { get set }
    func connect(to target: TransportTarget)
    func disconnect()
    @discardableResult
    func send(_ data: Data) -> Bool
}
