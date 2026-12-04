#if HIVE2 && os(iOS) && canImport(CarPlay)
import CarPlay
import Combine
import UIKit

// CarPlay voice-conversation scene (Milestone 4 of docs/plans/HIVE_VOICE_WATCH_CARPLAY.md).
//
// Needs the `com.apple.developer.carplay-voice-based-conversation` entitlement, which only the
// CarPlay build variant carries (docs/CARPLAY.md). Without it CarPlay never connects this scene.
//
// The car screen is a CPVoiceControlTemplate with five generic states and no message text.
// Audio runs only while that template is showing. A reply dictated here is saved as a draft
// on the phone; it is never signed or sent from the car.
//
// Written without a Swift toolchain on hand: see the PR for what was not compiled.

@MainActor
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var controller: CarPlayVoiceController?

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                  didConnect interfaceController: CPInterfaceController) {
        controller?.end()
        let controller = CarPlayVoiceController(interfaceController: interfaceController)
        self.controller = controller
        controller.present()
    }

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                  didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        // Disconnecting CarPlay ends the conversation and releases the audio session.
        controller?.end()
        controller = nil
    }
}

@MainActor
final class CarPlayVoiceController: NSObject, CPInterfaceControllerDelegate {
    private let interface: CPInterfaceController
    // The SwiftUI app's store belongs to its window scene; this scene reads with its own.
    private let store = HiveStore()
    private let session = VoiceSession(delivery: VoiceDelivery.forCarPlay(true))
    private var template: CPVoiceControlTemplate?
    private var debouncer = CarPlayStateDebouncer()
    private var activityWatch: AnyCancellable?
    private var flush: Task<Void, Never>?
    private var started = false
    private var ended = false

    init(interfaceController: CPInterfaceController) {
        interface = interfaceController
        super.init()
    }

    /// Voice-based conversation is an iOS 26.4 category. The app keeps its older deployment
    /// target, so on anything earlier the scene shows nothing and never listens.
    func present() {
        guard #available(iOS 26.4, *) else { return }
        let states = CarPlayVoiceState.allCases.map { state in
            CPVoiceControlState(identifier: state.rawValue, titleVariants: [state.title],
                                image: UIImage(systemName: state.symbolName), repeats: state.repeats)
        }
        let template = CPVoiceControlTemplate(voiceControlStates: states)
        // Stop on the leading side, Next on the trailing side. Neither is Send.
        template.leadingNavigationBarButtons = [button(.stop)]
        template.trailingNavigationBarButtons = [button(.next)]
        self.template = template
        interface.delegate = self
        activityWatch = session.$activity.sink { [weak self] activity in
            self?.show(CarPlayVoiceState(activity))
        }
        interface.setRootTemplate(template, animated: false, completion: nil)
    }

    func end() {
        guard !ended else { return }
        ended = true
        flush?.cancel()
        activityWatch = nil
        session.stop()
        interface.delegate = nil
    }

    private func button(_ action: CarPlayAction) -> CPBarButton {
        CPBarButton(title: action.title) { [weak self] _ in self?.perform(action) }
    }

    private func perform(_ action: CarPlayAction) {
        switch action {
        case .next: session.next()
        case .stop: session.stop()
        }
    }

    // MARK: State

    private func show(_ state: CarPlayVoiceState) {
        apply(debouncer.request(state, now: Date()))
    }

    private func apply(_ step: CarPlayStateDebouncer.Step) {
        switch step {
        case .show(let state):
            template?.activateVoiceControlState(withIdentifier: state.rawValue)
        case .wait(let seconds):
            // The template drops rapid changes: hold the newest and show it when due.
            flush?.cancel()
            flush = Task { [weak self] in
                try? await Task.sleep(for: .seconds(seconds))
                guard !Task.isCancelled, let self else { return }
                self.apply(self.debouncer.flush(now: Date()))
            }
        case .none:
            break
        }
    }

    // MARK: Template visibility

    /// The conversation starts once the voice template is on screen, and stops when it leaves.
    func templateDidAppear(_ aTemplate: CPTemplate, animated: Bool) {
        guard aTemplate === template, !started, !ended else { return }
        started = true
        Task { [weak self] in
            guard let self, !self.ended else { return }
            self.session.onOpen = nil
            await self.session.start(store: self.store)
        }
    }

    func templateDidDisappear(_ aTemplate: CPTemplate, animated: Bool) {
        guard aTemplate === template else { return }
        session.stop()
    }
}
#endif
