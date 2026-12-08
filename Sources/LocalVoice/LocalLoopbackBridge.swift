import Darwin
import Foundation

/// Pure loopback (127.0.0.1) IPC server + Darwin notification broadcaster.
/// Supports both result push (/latest) and zero-jump keyboard remote control
/// (/toggle, /start, /stop, /cancel, /sleep) without App Groups.
final class LocalLoopbackBridge: @unchecked Sendable {
    static let shared = LocalLoopbackBridge()

    static let port: UInt16 = 18923
    static let resultReadyNotification = "io.github.fideoj.localvoice.resultReady"
    static let stateChangedNotification = "io.github.fideoj.localvoice.stateChanged"

    var onCommand: ((String) -> Void)?

    private let stateLock = NSLock()
    private let acceptQueue = DispatchQueue(label: "io.github.fideoj.localvoice.bridge", qos: .userInitiated)

    private var listenFD: Int32 = -1
    private var isRunning = false

    private var currentState: String = "idle"
    private var isChannelWarm: Bool = false
    private var latestId: String = ""
    private var latestText: String = ""
    private var latestTimestamp: TimeInterval = 0
    private var latestModel: String = ""
    private var lastFetchedId: String = ""

    private init() {}

    func start() {
        stateLock.lock()
        if isRunning {
            stateLock.unlock()
            return
        }
        isRunning = true
        stateLock.unlock()

        acceptQueue.async { [weak self] in
            self?.runServerLoop()
        }
    }

    func updateState(_ state: String, warm: Bool? = nil) {
        stateLock.lock()
        let prevState = currentState
        let prevWarm = isChannelWarm
        currentState = state
        if let warm {
            isChannelWarm = warm
        }
        let changed = (prevState != currentState) || (prevWarm != isChannelWarm)
        stateLock.unlock()
        if changed {
            postDarwinNotification(Self.stateChangedNotification)
        }
    }

    @discardableResult
    func publishResult(text: String, model: String, keepState: String? = nil, warm: Bool? = nil) -> String {
        let id = UUID().uuidString
        stateLock.lock()
        latestId = id
        latestText = text
        latestTimestamp = Date().timeIntervalSince1970
        latestModel = model
        if let keepState {
            currentState = keepState
        } else {
            currentState = isChannelWarm ? "standby" : "idle"
        }
        if let warm {
            isChannelWarm = warm
        }
        stateLock.unlock()

        postDarwinNotification(Self.resultReadyNotification)
        return id
    }

    func wasFetched(id: String) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return !id.isEmpty && lastFetchedId == id
    }

    private func postDarwinNotification(_ name: String) {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterPostNotification(
            center,
            CFNotificationName(rawValue: name as CFString),
            nil,
            nil,
            true
        )
    }

    private func runServerLoop() {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            markStopped()
            return
        }

        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = Self.port.bigEndian
        addr.sin_addr = in_addr(s_addr: UInt32(INADDR_LOOPBACK).bigEndian)

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0, listen(fd, 16) == 0 else {
            close(fd)
            markStopped()
            return
        }

        stateLock.lock()
        listenFD = fd
        stateLock.unlock()
        AppLogger.log("INFO", "Local loopback keyboard bridge listening on 127.0.0.1:\(Self.port)")

        while true {
            var clientAddr = sockaddr_in()
            var clientLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let clientFD = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    accept(fd, sockPtr, &clientLen)
                }
            }
            if clientFD < 0 {
                if errno == EINTR { continue }
                break
            }
            handleClient(clientFD)
        }

        close(fd)
        markStopped()
    }

    private func markStopped() {
        stateLock.lock()
        isRunning = false
        listenFD = -1
        stateLock.unlock()
    }

    private func handleClient(_ clientFD: Int32) {
        defer { close(clientFD) }
        var yes: Int32 = 1
        setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))

        var tv = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(clientFD, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(clientFD, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var buf = [UInt8](repeating: 0, count: 1024)
        let n = recv(clientFD, &buf, buf.count, 0)
        let request = n > 0 ? String(bytes: buf.prefix(n), encoding: .utf8) ?? "" : ""
        let firstLine = request.split(separator: "\r\n").first.map(String.init) ?? ""
        let path = firstLine.split(separator: " ").dropFirst().first.map(String.init) ?? "/latest"

        var dispatchedCommand: String? = nil
        if path.hasPrefix("/toggle") {
            dispatchedCommand = "toggle"
        } else if path.hasPrefix("/start") {
            dispatchedCommand = "start"
        } else if path.hasPrefix("/stop") {
            dispatchedCommand = "stop"
        } else if path.hasPrefix("/cancel") {
            dispatchedCommand = "cancel"
        } else if path.hasPrefix("/sleep") {
            dispatchedCommand = "sleep"
        }

        let payload: [String: Any]
        stateLock.lock()
        if path.hasPrefix("/latest") && !latestId.isEmpty {
            lastFetchedId = latestId
        }
        payload = [
            "state": currentState,
            "warm": isChannelWarm,
            "id": latestId,
            "text": latestText,
            "model": latestModel,
            "ts": latestTimestamp,
            "accepted": dispatchedCommand != nil,
        ]
        stateLock.unlock()

        if let cmd = dispatchedCommand, let handler = onCommand {
            handler(cmd)
        }

        let bodyData = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{}".utf8)
        let header = "HTTP/1.1 200 OK\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: \(bodyData.count)\r\nConnection: close\r\n\r\n"
        var response = Data(header.utf8)
        response.append(bodyData)

        response.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var sent = 0
            while sent < response.count {
                let written = send(clientFD, base.advanced(by: sent), response.count - sent, 0)
                if written <= 0 { break }
                sent += written
            }
        }
    }
}
