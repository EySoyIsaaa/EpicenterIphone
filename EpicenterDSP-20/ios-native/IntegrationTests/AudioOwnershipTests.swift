import AVFoundation
import XCTest
@testable import EpicenterDSP

/// Build 26: session ownership, handoff order and stale-callback invalidation, exercised
/// with the real `AudioSessionAuthority`, `AudioRouteCoordinator` and Local
/// `NativeAudioSessionManager` over a fake session. Nothing here touches the shared
/// AVAudioSession or any singleton, so the tests are order-independent.
final class AudioOwnershipTests: XCTestCase {
    private var session: FakeAudioSession!
    private var authority: AudioSessionAuthority!
    private var coordinator: AudioRouteCoordinator!
    private var local: NativeAudioSessionManager!
    private var yields: [HandoffRecipe] = []
    private var resumes = 0

    override func setUp() {
        super.setUp()
        session = FakeAudioSession()
        authority = AudioSessionAuthority(session: session)
        coordinator = AudioRouteCoordinator(authority: authority)
        local = NativeAudioSessionManager(authority: authority)
        yields = []
        resumes = 0
        coordinator.localHooks = LocalEngineHooks(
            yieldForGlobal: { [unowned self] recipe in
                self.yields.append(recipe)
                return self.local.yieldOwnership(deactivate: recipe.deactivate)
            },
            resumeMediaServices: { [unowned self] in self.resumes += 1 },
            describe: { "fake local" }
        )
    }

    override func tearDown() {
        local = nil
        coordinator = nil
        authority = nil
        session = nil
        super.tearDown()
    }

    // MARK: Local admission

    func testLocalAdmissionIsCheckedBeforeAnySessionCall() {
        authority.reserveGlobal()
        XCTAssertThrowsError(try local.activate()) { error in
            XCTAssertEqual(error as? LocalSessionError, .rejected(.globalReserved))
            XCTAssertEqual((error as? LocalSessionError)?.code, "global_route_active")
        }
        XCTAssertEqual(session.operations, [], "a rejected Local must not touch the session")
    }

    func testVirtualOutputRejectsLocalWithoutTouchingSession() {
        session.outputs = [AudioRoutePort(type: "MediaDeviceExtension", name: "EpicenterDSP Global",
                                          uid: "route:45504943-474C-4F42-8000-000000000001")]
        XCTAssertThrowsError(try local.activate()) { error in
            XCTAssertEqual(error as? LocalSessionError, .rejected(.virtualOutput))
        }
        XCTAssertEqual(session.operations, [])
        XCTAssertEqual(authority.owner, .none)
    }

    func testLocalActivationOrderAndReuse() throws {
        try local.activate()
        try local.activate()
        XCTAssertEqual(session.operations, ["category(AVAudioSessionCategoryPlayback,0)", "active(true,notify=false)",
                                            "category(AVAudioSessionCategoryPlayback,0)"])
        XCTAssertEqual(authority.owner, .local)
        XCTAssertTrue(local.ownsSession)
    }

    // MARK: Handoff recipes

    func testCandidateRecipeYieldsAtArmAndDeactivatesBeforeGlobalClaims() throws {
        try local.activate()
        let localEpoch = try XCTUnwrap(local.epoch)
        session.operations.removeAll()

        XCTAssertTrue(coordinator.globalWillArm(recipe: HandoffRecipe.candidate))
        XCTAssertEqual(yields, [HandoffRecipe.candidate])
        XCTAssertEqual(session.operations, ["active(false,notify=true)"])
        XCTAssertEqual(authority.owner, .none)
        XCTAssertTrue(authority.isGlobalReserved)
        XCTAssertEqual(coordinator.phase, .globalArmed)

        // A late Local callback with the old epoch can no longer touch the session.
        XCTAssertThrowsError(try authority.perform("late Local", owner: .local, epoch: localEpoch) { try $0.setActive(true) })
        XCTAssertThrowsError(try local.activate())

        let globalEpoch = try XCTUnwrap(coordinator.globalPeerArrived())
        XCTAssertEqual(yields.count, 1, "the peer must not trigger a second yield")
        XCTAssertEqual(authority.owner, .global)
        XCTAssertEqual(coordinator.phase, .globalActive)
        XCTAssertGreaterThan(globalEpoch, localEpoch)
        try authority.perform("Global.setActive(true)", owner: .global, epoch: globalEpoch) { try $0.setActive(true) }

        coordinator.globalGateChanged(blocked: true)
        XCTAssertEqual(coordinator.phase, .globalBlocked)
        coordinator.globalGateChanged(blocked: false)
        XCTAssertEqual(coordinator.phase, .globalActive)

        // Peer lost: Global gives the session back but the intent remains; Local stays out.
        coordinator.globalReleased(epoch: globalEpoch, reason: "peer lost")
        XCTAssertEqual(authority.owner, .none)
        XCTAssertEqual(coordinator.phase, .globalArmed)
        XCTAssertThrowsError(try local.activate())
        XCTAssertEqual(resumes, 0, "media services return only when the user turns Global off")

        coordinator.globalDisarmed()
        XCTAssertEqual(resumes, 1)
        XCTAssertFalse(authority.isGlobalReserved)
        XCTAssertEqual(coordinator.phase, .idle, "nothing resumes by itself")
        try local.activate()
        XCTAssertGreaterThan(try XCTUnwrap(local.epoch), globalEpoch)
    }

    func testBuild25RecipeYieldsWhenThePeerArrivesWithoutDeactivating() throws {
        let build25 = HandoffRecipe.Variant.build25.recipe
        try local.activate()
        session.operations.removeAll()

        XCTAssertTrue(coordinator.globalWillArm(recipe: build25))
        XCTAssertEqual(yields, [], "build 25 hands off at peer time")
        XCTAssertEqual(authority.owner, .local)
        XCTAssertThrowsError(try local.activate(), "armed: Local is already blocked by the reservation")

        XCTAssertNotNil(coordinator.globalPeerArrived())
        XCTAssertEqual(yields, [build25])
        XCTAssertEqual(session.operations, [], "no deactivation in the build 25 recipe")
        XCTAssertEqual(authority.owner, .global)
    }

    func testFailedDeactivationStillReleasesOwnership() throws {
        try local.activate()
        session.failDeactivate = true
        XCTAssertTrue(coordinator.globalWillArm(recipe: HandoffRecipe.candidate))
        XCTAssertEqual(authority.owner, .none)
        XCTAssertTrue(coordinator.handoffReport.contains("deactivate failed"), coordinator.handoffReport)
        XCTAssertNotNil(coordinator.globalPeerArrived(), "Global is never blocked by a Local that could not deactivate")
    }

    func testRecipeMatrixChangesOneVariableAtATime() {
        let variants = HandoffRecipe.Variant.allCases
        XCTAssertEqual(Set(variants.map(\.matrixLabel)).count, variants.count)
        let d = HandoffRecipe.Variant.stopOnly.recipe
        let e = HandoffRecipe.Variant.stopDeactivate.recipe
        let f = HandoffRecipe.Variant.stopMedia.recipe
        let g = HandoffRecipe.Variant.stopMediaDeactivate.recipe
        XCTAssertTrue([d, e, f, g].allSatisfy { $0.stopIO && $0.atArm && $0.speakerOverride })
        XCTAssertEqual([d.withdrawMedia, d.deactivate], [false, false])
        XCTAssertEqual([e.withdrawMedia, e.deactivate], [false, true])
        XCTAssertEqual([f.withdrawMedia, f.deactivate], [true, false])
        XCTAssertEqual([g.withdrawMedia, g.deactivate], [true, true])
        let build25 = HandoffRecipe.Variant.build25.recipe
        XCTAssertEqual([build25.stopIO, build25.withdrawMedia, build25.deactivate, build25.atArm], [false, true, false, false])
        XCTAssertEqual(HandoffRecipe.candidate, g)
    }

    // MARK: Invalidation

    func testMediaServicesResetInvalidatesEveryOutstandingEpoch() throws {
        XCTAssertTrue(coordinator.globalWillArm(recipe: HandoffRecipe.candidate))
        let before = try XCTUnwrap(coordinator.globalPeerArrived())
        coordinator.mediaServicesWereReset()
        XCTAssertEqual(authority.owner, .none)
        XCTAssertTrue(authority.isGlobalReserved, "the user's intent survives a reset")
        XCTAssertEqual(coordinator.phase, .globalArmed)
        let after = try XCTUnwrap(coordinator.globalPeerArrived())
        XCTAssertNotEqual(before, after)
        session.operations.removeAll()
        XCTAssertThrowsError(try authority.perform("stale Global", owner: .global, epoch: before) { try $0.setActive(false) }) { error in
            XCTAssertEqual(error as? AudioSessionAuthorityError, .staleEpoch(requested: before, current: after))
        }
        XCTAssertFalse(authority.release(.global, epoch: before, reason: "stale"))
        XCTAssertEqual(authority.owner, .global)
        XCTAssertEqual(session.operations, [])
    }

    func testClaimGlobalRequiresTheReservation() {
        XCTAssertNil(authority.claimGlobal())
        XCTAssertNil(coordinator.globalPeerArrived())
        XCTAssertEqual(authority.owner, .none)
    }

    // MARK: PCM laboratory

    func testLabIsExclusiveWithGlobalAndLocal() throws {
        authority.reserveGlobal()
        XCTAssertNil(coordinator.claimLab())
        authority.cancelGlobalReservation()

        try local.activate()
        let lab = try XCTUnwrap(coordinator.claimLab())
        XCTAssertEqual(authority.owner, .lab)
        XCTAssertEqual(yields.count, 1)
        XCTAssertThrowsError(try local.activate()) { error in
            XCTAssertEqual(error as? LocalSessionError, .rejected(.heldBy(.lab)))
        }
        XCTAssertFalse(coordinator.globalWillArm(recipe: HandoffRecipe.candidate), "Global cannot arm over the lab")

        coordinator.releaseLab(epoch: lab)
        XCTAssertEqual(authority.owner, .none)
        XCTAssertEqual(resumes, 1)
        try local.activate()
    }
}

/// Build 26: DSPParameterStore persistence and migration, on an isolated defaults suite.
final class DSPParameterStoreTests: XCTestCase {
    private var suite: String!
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        suite = "build26.dsp.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testFreshInstallUsesCommercialDefaults() {
        let store = DSPParameterStore(defaults: defaults)
        XCTAssertEqual(store.manual, DSPConfiguration())
        XCTAssertEqual(store.manual.volume, 100)
        XCTAssertEqual(store.manual.preamp, 0)
    }

    func testMigratesTheOnlyDSPPreferenceCommercial12Persisted() {
        defaults.set("headphones", forKey: "epicenterMode")
        let store = DSPParameterStore(defaults: defaults)
        var expected = DSPConfiguration()
        expected.headphones = true
        XCTAssertEqual(store.manual, expected)
    }

    func testMigratesTheGlobalPrototypeControls() throws {
        let gains = (0..<31).map { Double($0 % 5) - 2 }
        let prototype: [String: Any] = ["bypass": false, "headphones": false, "eqEnabled": true, "intensity": 70.0,
                                        "sweep": 50.0, "width": 40.0, "balance": 90.0, "volume": 80.0,
                                        "preamp": -3.0, "gains": gains]
        defaults.set(try JSONSerialization.data(withJSONObject: prototype), forKey: "fusion.global.controls")
        let manual = DSPParameterStore(defaults: defaults).manual
        XCTAssertTrue(manual.enabled)
        XCTAssertEqual(manual.intensity, 70)
        XCTAssertEqual(manual.volume, 80)
        XCTAssertEqual(manual.preamp, -3)
        XCTAssertEqual(manual.bands, gains)
    }

    func testUpdatesPersistAndClampPreamp() {
        let store = DSPParameterStore(defaults: defaults)
        store.update {
            $0.enabled = true
            $0.headphones = true
            $0.intensity = 55
            $0.preamp = 30
        }
        XCTAssertEqual(store.revision, 1)
        store.update { $0.intensity = 55 }
        XCTAssertEqual(store.revision, 1, "no-op edits do not bump the revision")
        XCTAssertEqual(store.manual.preamp, 12, "preamp is limited to ±12 dB")
        let reopened = DSPParameterStore(defaults: defaults)
        XCTAssertEqual(reopened.manual, store.manual)
        XCTAssertEqual(defaults.string(forKey: "epicenterMode"), "headphones", "12.0-compatible key kept in sync")
    }

    func testTurningEpicenterOffKeepsEQPreampAndEffects() {
        let store = DSPParameterStore(defaults: defaults)
        store.update {
            $0.enabled = true
            $0.eqEnabled = true
            $0.bands[4] = 3
            $0.preamp = -2
            $0.reverb = true
        }
        store.update { $0.enabled = false }
        XCTAssertTrue(store.manual.eqEnabled)
        XCTAssertEqual(store.manual.bands[4], 3)
        XCTAssertEqual(store.manual.preamp, -2)
        XCTAssertTrue(store.manual.reverb)
    }
}

final class FakeAudioSession: AudioSessionControlling {
    var outputs = [AudioRoutePort(type: AVAudioSession.Port.builtInSpeaker.rawValue, name: "Speaker", uid: "Speaker")]
    var operations: [String] = []
    var failDeactivate = false
    var stateSummary: String { "fake outputs=\(outputs.map(\.name))" }

    func setCategory(_ category: AVAudioSession.Category, mode: AVAudioSession.Mode,
                     options: AVAudioSession.CategoryOptions) throws {
        operations.append("category(\(category.rawValue),\(options.rawValue))")
    }
    func setActive(_ active: Bool, notifyOthers: Bool) throws {
        if !active && failDeactivate { throw NSError(domain: NSOSStatusErrorDomain, code: 560030580) }
        operations.append("active(\(active),notify=\(notifyOthers))")
    }
    func setPreferredSampleRate(_ rate: Double) throws { operations.append("rate(\(Int(rate)))") }
    func setPreferredIOBufferDuration(_ duration: TimeInterval) throws { operations.append("io(\(duration))") }
    func preferBuiltInMicrophone() throws { operations.append("builtInMic") }
    func overrideOutputAudioPort(_ port: AVAudioSession.PortOverride) throws { operations.append("override(\(port.rawValue))") }
}
