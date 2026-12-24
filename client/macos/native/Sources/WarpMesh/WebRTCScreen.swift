import AppKit
import Foundation
import WebRTC

/// Native macOS WebRTC receiver. Video arrives as H264 over SRTP/RTP from the
/// Node Pion track and is rendered by WebRTC's Metal view (hardware decode).
final class WebRTCScreenController: NSObject, RTCPeerConnectionDelegate {
    private let factory: RTCPeerConnectionFactory
    private var pc: RTCPeerConnection?
    private weak var renderView: RTCMTLVideoView?
    private var remoteTrack: RTCVideoTrack?
    private var remoteDescriptionReady = false
    private var pendingCandidates: [RTCIceCandidate] = []
    var onState: ((String, Bool) -> Void)?
    var onError: ((String) -> Void)?
    var onSendSignal: (([String: Any]) -> Void)?

    init(renderView: RTCMTLVideoView) {
        self.renderView = renderView
        self.factory = RTCPeerConnectionFactory(
            encoderFactory: RTCDefaultVideoEncoderFactory(),
            decoderFactory: RTCDefaultVideoDecoderFactory()
        )
        super.init()
    }

    func start(iceServers raw: [[String: Any]]) {
        let config = RTCConfiguration()
        config.sdpSemantics = .unifiedPlan
        config.iceServers = raw.map { item in
            let urls: [String] = (item["urls"] as? [String]) ?? ((item["urls"] as? String).map { [$0] } ?? [])
            let username = item["username"] as? String
            let credential = item["credential"] as? String
            return RTCIceServer(urlStrings: urls, username: username, credential: credential)
        }
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        guard let peer = factory.peerConnection(with: config, constraints: constraints, delegate: self) else {
            onError?("无法创建 WebRTC PeerConnection")
            return
        }
        pc = peer
        let init0 = RTCRtpTransceiverInit()
        init0.direction = .recvOnly
        _ = peer.addTransceiver(of: .video, init: init0)
        peer.offer(for: constraints) { [weak self] sdp, error in
            guard let self else { return }
            if let error {
                DispatchQueue.main.async { self.onError?("创建 WebRTC offer 失败：\(error.localizedDescription)") }
                return
            }
            guard let sdp else { return }
            peer.setLocalDescription(sdp) { [weak self] err in
                guard let self else { return }
                if let err {
                    DispatchQueue.main.async { self.onError?("设置本地 SDP 失败：\(err.localizedDescription)") }
                    return
                }
                let payload: [String: Any] = ["type": "offer", "sdp": sdp.sdp]
                if let data = try? JSONSerialization.data(withJSONObject: payload) {
                    self.onSendSignal?([
                        "type": "screen-media:offer",
                        "data": data.base64EncodedString(),
                    ])
                }
            }
        }
    }

    func handleAnswer(base64: String) {
        guard let pc,
              let data = Data(base64Encoded: base64),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sdp = obj["sdp"] as? String else { return }
        let desc = RTCSessionDescription(type: .answer, sdp: sdp)
        pc.setRemoteDescription(desc) { [weak self] error in
            guard let self else { return }
            if let error {
                DispatchQueue.main.async { self.onError?("设置远端 SDP 失败：\(error.localizedDescription)") }
                return
            }
            self.remoteDescriptionReady = true
            for c in self.pendingCandidates {
                pc.add(c) { _ in }
            }
            self.pendingCandidates.removeAll()
            DispatchQueue.main.async { self.onState?("WebRTC 已协商 · 等待视频", false) }
        }
    }

    func handleIce(base64: String) {
        guard let pc,
              let data = Data(base64Encoded: base64),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidate = obj["candidate"] as? String else { return }
        let mid = obj["sdpMid"] as? String
        let idx = (obj["sdpMLineIndex"] as? NSNumber)?.int32Value ?? 0
        let ice = RTCIceCandidate(sdp: candidate, sdpMLineIndex: idx, sdpMid: mid)
        if remoteDescriptionReady {
            pc.add(ice) { _ in }
        } else {
            pendingCandidates.append(ice)
        }
    }

    func close() {
        if let old = remoteTrack, let view = renderView { old.remove(view) }
        remoteTrack = nil
        pc?.close()
        pc = nil
        pendingCandidates.removeAll()
    }

    private func attach(_ track: RTCVideoTrack) {
        guard remoteTrack !== track else { return }
        if let old = remoteTrack, let view = renderView { old.remove(view) }
        remoteTrack = track
        if let view = renderView { track.add(view) }
        DispatchQueue.main.async { [weak self] in
            self?.onState?("WebRTC · H264 直播中", true)
        }
    }

    // MARK: - RTCPeerConnectionDelegate

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {
        for track in stream.videoTracks { attach(track) }
    }
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        switch newState {
        case .connected, .completed:
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if self.remoteTrack != nil { self.onState?("WebRTC · H264 直播中", true) }
                else { self.onState?("WebRTC 已连接 · 等待视频", false) }
            }
        case .failed:
            DispatchQueue.main.async { [weak self] in self?.onError?("WebRTC ICE 连接失败") }
        default: break
        }
    }
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        var obj: [String: Any] = [
            "candidate": candidate.sdp,
            "sdpMid": candidate.sdpMid ?? "",
            "sdpMLineIndex": candidate.sdpMLineIndex,
        ]
        if let uf = candidate.usernameFragment { obj["usernameFragment"] = uf }
        if let data = try? JSONSerialization.data(withJSONObject: obj) {
            onSendSignal?(["type": "screen-media:ice", "data": data.base64EncodedString()])
        }
    }
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didStartReceivingOn transceiver: RTCRtpTransceiver) {
        if let track = transceiver.receiver.track as? RTCVideoTrack { attach(track) }
    }
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd receiver: RTCRtpReceiver, streams: [RTCMediaStream]) {
        if let track = receiver.track as? RTCVideoTrack { attach(track) }
    }
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCPeerConnectionState) {
        switch newState {
        case .connected:
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if self.remoteTrack != nil { self.onState?("WebRTC · H264 直播中", true) }
                else { self.onState?("WebRTC 已连接 · 等待视频", false) }
            }
        case .failed:
            DispatchQueue.main.async { [weak self] in self?.onError?("WebRTC 连接失败") }
        case .disconnected:
            DispatchQueue.main.async { [weak self] in self?.onState?("WebRTC 重连中", false) }
        default: break
        }
    }
}
