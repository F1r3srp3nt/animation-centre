//
//  HCGAnimationPlayerSwiftUI.swift
//  HCGAnimationPlayer — Hakmi Capital Group
//
//  SwiftUI surface of the player:
//
//      @StateObject var player = HCGAnimationPlayerController()
//      HCGAnimationPlayer(controller: player)
//          .onAppear { try? player.load(packageAt: url, autoplay: false) }
//      Button("Launch") { player.trigger("app.play") }
//

#if canImport(SceneKit) && canImport(SwiftUI)
import Combine
import Foundation
import HCGAnimationEngine
import HCGAnimationFormat
import HCGAnimationPack
import SwiftUI

@MainActor
public final class HCGAnimationPlayerController: ObservableObject {
    @Published public private(set) var status: PlayerStatus?
    @Published public private(set) var packageName: String?
    @Published public private(set) var errorMessage: String?
    public private(set) weak var view: HCGAnimationPlayerView?
    private var pending: (() -> Void)?

    public init() {}

    func attach(_ v: HCGAnimationPlayerView) {
        view = v
        v.onStatusChange = { [weak self] s in self?.status = s }
        pending?()
        pending = nil
    }

    /// Loads a package (now, or as soon as the view exists).
    public func load(packageAt url: URL, autoplay: Bool? = nil, verify: Bool = true) throws {
        if view == nil {
            // Validate now so errors surface immediately; load into the view when it appears.
            let p = try PackageReader.load(folder: url, verifyHashes: verify)
            pending = { [weak self] in self?.load(p, autoplay: autoplay) }
            packageName = p.manifest.name
            return
        }
        let p = try PackageReader.load(folder: url, verifyHashes: verify)
        load(p, autoplay: autoplay)
    }

    public func load(_ p: AnimationPackage, autoplay: Bool? = nil) {
        guard let v = view else { pending = { [weak self] in self?.load(p, autoplay: autoplay) }; return }
        v.autoplay = autoplay
        do {
            try v.load(p)
            packageName = p.manifest.name
            errorMessage = v.lastError
        } catch {
            errorMessage = error.localizedDescription
        }
        status = v.status
    }

    public func send(_ c: ControlCommand) {
        do { try view?.send(c); errorMessage = nil } catch { errorMessage = error.localizedDescription }
        status = view?.status
    }

    @discardableResult
    public func trigger(_ event: String) -> Int {
        let n = view?.trigger(event) ?? 0
        status = view?.status
        return n
    }

    public func setParameter(_ id: String, _ value: AnimValue) { send(.setParameter(id: id, value: value)) }
}

#if canImport(AppKit)
public struct HCGAnimationPlayer: NSViewRepresentable {
    @ObservedObject var controller: HCGAnimationPlayerController
    public init(controller: HCGAnimationPlayerController) { self.controller = controller }
    public func makeNSView(context: Context) -> HCGAnimationPlayerView {
        let v = HCGAnimationPlayerView(frame: .zero)
        controller.attach(v)
        return v
    }
    public func updateNSView(_ nsView: HCGAnimationPlayerView, context: Context) {}
}
#else
public struct HCGAnimationPlayer: UIViewRepresentable {
    @ObservedObject var controller: HCGAnimationPlayerController
    public init(controller: HCGAnimationPlayerController) { self.controller = controller }
    public func makeUIView(context: Context) -> HCGAnimationPlayerView {
        let v = HCGAnimationPlayerView(frame: .zero)
        controller.attach(v)
        return v
    }
    public func updateUIView(_ uiView: HCGAnimationPlayerView, context: Context) {}
}
#endif
#endif
