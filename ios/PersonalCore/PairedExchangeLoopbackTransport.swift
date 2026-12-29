import Darwin
import Foundation

public struct PairedExchangeWireAck: Codable, Equatable, Sendable {
    public let status: String
    public let code: String?
    public let message: String
    public let transferBatchId: String?
    public let packageVersion: Int?

    public init(
        status: String,
        code: String? = nil,
        message: String,
        transferBatchId: String? = nil,
        packageVersion: Int? = nil
    ) {
        self.status = status
        self.code = code
        self.message = message
        self.transferBatchId = transferBatchId
        self.packageVersion = packageVersion
    }

    enum CodingKeys: String, CodingKey {
        case status
        case code
        case message
        case transferBatchId = "transfer_batch_id"
        case packageVersion = "package_version"
    }
}

/// Strictly local loopback (`127.0.0.1` ONLY) length-prefixed framed TCP transport for PA-24.
/// Never binds or connects to non-loopback interfaces or public hosts; purely local socket I/O.
public final class PairedExchangeLoopbackServer: @unchecked Sendable {
    public static let maxFrameBytes: Int = 16 * 1024 * 1024

    private let lock = NSLock()
    private var listenFD: Int32 = -1
    private var isRunning = false
    private let acceptQueue = DispatchQueue(label: "local.personal.pa24.loopback.server", qos: .userInitiated)
    private let handler: @Sendable (Result<Data, PairedExchangeError>) -> PairedExchangeWireAck

    public private(set) var port: UInt16 = 0

    public init(
        handler: @escaping @Sendable (Result<Data, PairedExchangeError>) -> PairedExchangeWireAck
    ) {
        self.handler = handler
    }

    deinit {
        stop()
    }

    public func start(port requestedPort: UInt16 = 0) throws -> UInt16 {
        let alreadyRunning: Bool = lock.withLock {
            if isRunning || listenFD >= 0 {
                return true
            }
            isRunning = true
            return false
        }
        guard !alreadyRunning else {
            throw PairedExchangeError.interruptedTransfer("本机回环监听已在运行")
        }

        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            lock.withLock { isRunning = false }
            throw PairedExchangeError.interruptedTransfer("无法创建本机回环监听套接字")
        }
        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = requestedPort.bigEndian
        // Strictly bind INADDR_LOOPBACK (127.0.0.1) — never exposes to public network.
        addr.sin_addr = in_addr(s_addr: INADDR_LOOPBACK.bigEndian)

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            Darwin.close(fd)
            lock.withLock { isRunning = false }
            throw PairedExchangeError.interruptedTransfer("本机回环端口绑定失败")
        }
        guard Darwin.listen(fd, 16) == 0 else {
            Darwin.close(fd)
            lock.withLock { isRunning = false }
            throw PairedExchangeError.interruptedTransfer("本机回环监听启动失败")
        }

        var boundAddr = sockaddr_in()
        var boundLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let getsockResult = withUnsafeMutablePointer(to: &boundAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.getsockname(fd, sockPtr, &boundLen)
            }
        }
        guard getsockResult == 0 else {
            Darwin.close(fd)
            lock.withLock { isRunning = false }
            throw PairedExchangeError.interruptedTransfer("无法读取本机回环监听端口")
        }

        let actualPort = UInt16(bigEndian: boundAddr.sin_port)
        lock.withLock {
            self.listenFD = fd
            self.port = actualPort
            self.isRunning = true
        }

        acceptQueue.async { [weak self] in
            defer { Darwin.close(fd) }
            self?.acceptLoop(listenFD: fd)
        }
        return actualPort
    }

    public func stop() {
        lock.withLock {
            isRunning = false
            listenFD = -1
            port = 0
        }
    }

    private func acceptLoop(listenFD: Int32) {
        while true {
            let stillRunning = lock.withLock { isRunning && self.listenFD == listenFD }
            if !stillRunning { break }

            var pfd = pollfd(fd: listenFD, events: Int16(POLLIN), revents: 0)
            let ready = Darwin.poll(&pfd, 1, 50)
            if ready == 0 {
                continue
            }
            if ready < 0 {
                if errno == EINTR { continue }
                break
            }
            if (pfd.revents & Int16(POLLNVAL | POLLERR | POLLHUP)) != 0 {
                break
            }
            guard (pfd.revents & Int16(POLLIN)) != 0 else { continue }

            let stillRunningBeforeAccept = lock.withLock { isRunning && self.listenFD == listenFD }
            if !stillRunningBeforeAccept { break }

            var clientAddr = sockaddr_in()
            var addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let clientFD = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.accept(listenFD, sockPtr, &addrLen)
                }
            }
            if clientFD < 0 {
                let running = lock.withLock { isRunning }
                if !running { break }
                if errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK { continue }
                break
            }
            var noSigPipe: Int32 = 1
            setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
            Self.configureSocketTimeouts(fd: clientFD, seconds: 5)
            handleClient(fd: clientFD)
            Darwin.close(clientFD)
        }
    }

    private func handleClient(fd: Int32) {
        let frameResult = Self.readFrame(from: fd)
        let ack = handler(frameResult)
        if let ackData = try? JSONEncoder().encode(ack) {
            _ = Self.writeFrame(ackData, to: fd, truncateAfterBytes: nil)
        }
    }

    static func configureSocketTimeouts(fd: Int32, seconds: Int) {
        var tv = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    }

    static func readExact(_ count: Int, from fd: Int32) -> Data? {
        guard count >= 0, count <= maxFrameBytes else { return nil }
        var data = Data(count: count)
        var offset = 0
        while offset < count {
            let n: Int = data.withUnsafeMutableBytes { rawBuf in
                guard let base = rawBuf.baseAddress else { return -1 }
                return Darwin.recv(fd, base.advanced(by: offset), count - offset, 0)
            }
            if n < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if n == 0 {
                // Peer disconnected before sending the full frame (interrupted transfer).
                return nil
            }
            offset += n
        }
        return data
    }

    static func readFrame(from fd: Int32) -> Result<Data, PairedExchangeError> {
        guard let lengthData = readExact(4, from: fd), lengthData.count == 4 else {
            return .failure(.interruptedTransfer("连接在读取帧长度前中断"))
        }
        let length = (UInt32(lengthData[0]) << 24)
            | (UInt32(lengthData[1]) << 16)
            | (UInt32(lengthData[2]) << 8)
            | UInt32(lengthData[3])
        guard length > 0, Int(length) <= maxFrameBytes else {
            return .failure(.interruptedTransfer("帧长度非法或超出上限"))
        }
        guard let payload = readExact(Int(length), from: fd), payload.count == Int(length) else {
            return .failure(.interruptedTransfer("传输中途断开，数据不完整"))
        }
        return .success(payload)
    }

    static func writeFrame(_ payload: Data, to fd: Int32, truncateAfterBytes: Int?) -> Bool {
        guard !payload.isEmpty, payload.count <= maxFrameBytes else { return false }
        let len = UInt32(payload.count)
        var framed = Data(capacity: 4 + payload.count)
        framed.append(UInt8((len >> 24) & 0xFF))
        framed.append(UInt8((len >> 16) & 0xFF))
        framed.append(UInt8((len >> 8) & 0xFF))
        framed.append(UInt8(len & 0xFF))
        framed.append(payload)

        let bytesToSend: Data
        if let truncateAfterBytes, truncateAfterBytes >= 0, truncateAfterBytes < framed.count {
            bytesToSend = framed.prefix(truncateAfterBytes)
        } else {
            bytesToSend = framed
        }

        var offset = 0
        while offset < bytesToSend.count {
            let n: Int = bytesToSend.withUnsafeBytes { rawBuf in
                guard let base = rawBuf.baseAddress else { return -1 }
                return Darwin.send(fd, base.advanced(by: offset), bytesToSend.count - offset, 0)
            }
            if n < 0 {
                if errno == EINTR { continue }
                return false
            }
            if n == 0 { return false }
            offset += n
        }
        return true
    }
}

public enum PairedExchangeLoopbackClient {
    public static func sendEnvelope(
        _ envelope: PairedExchangeEnvelope,
        host: String = "127.0.0.1",
        port: UInt16,
        truncateAfterBytes: Int? = nil
    ) throws -> PairedExchangeWireAck {
        guard PairedExchangeProtocol.isStrictLoopbackHost(host) else {
            throw PairedExchangeError.publicNetworkDisallowed(host)
        }
        let payloadData = try JSONEncoder().encode(envelope)
        return try sendRawFrame(payloadData, host: host, port: port, truncateAfterBytes: truncateAfterBytes)
    }

    public static func sendRawFrame(
        _ payloadData: Data,
        host: String = "127.0.0.1",
        port: UInt16,
        truncateAfterBytes: Int? = nil
    ) throws -> PairedExchangeWireAck {
        guard PairedExchangeProtocol.isStrictLoopbackHost(host) else {
            throw PairedExchangeError.publicNetworkDisallowed(host)
        }
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw PairedExchangeError.interruptedTransfer("无法创建本机回环客户端套接字")
        }
        defer { Darwin.close(fd) }
        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        PairedExchangeLoopbackServer.configureSocketTimeouts(fd: fd, seconds: 5)

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: INADDR_LOOPBACK.bigEndian)

        let connectResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard connectResult == 0 else {
            throw PairedExchangeError.interruptedTransfer("无法连接本机回环接收端（127.0.0.1:\(port)）")
        }

        let wrote = PairedExchangeLoopbackServer.writeFrame(
            payloadData,
            to: fd,
            truncateAfterBytes: truncateAfterBytes
        )
        if let truncateAfterBytes, truncateAfterBytes < payloadData.count + 4 {
            // Deliberately close connection mid-stream to simulate interrupted transfer.
            Darwin.shutdown(fd, SHUT_WR)
            if case .success(let ackBytes) = PairedExchangeLoopbackServer.readFrame(from: fd),
               let ack = try? JSONDecoder().decode(PairedExchangeWireAck.self, from: ackBytes) {
                return ack
            }
            throw PairedExchangeError.interruptedTransfer("发送在 \(truncateAfterBytes) 字节处中断")
        }
        guard wrote else {
            throw PairedExchangeError.interruptedTransfer("发送数据帧失败")
        }

        let ackFrame = PairedExchangeLoopbackServer.readFrame(from: fd)
        switch ackFrame {
        case .success(let ackData):
            do {
                return try JSONDecoder().decode(PairedExchangeWireAck.self, from: ackData)
            } catch {
                throw PairedExchangeError.interruptedTransfer("回执格式无效")
            }
        case .failure(let err):
            throw err
        }
    }
}
