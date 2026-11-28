import XCTest
@testable import AppCore

final class AdUnitSelectionTests: XCTestCase {
    func testUnityDefaultPlacementIDs() {
        // Ad Units Unity's dashboard created for both games (Automatic_*).
        XCTAssertEqual(UnityAdsPlacements.banner, "Automatic_Banner")
        XCTAssertEqual(UnityAdsPlacements.interstitial, "Automatic_Interstitial")
    }

    func testOnlyProductionTurnsTestModeOff() {
        XCTAssertTrue(AdUnitSelection.demo.isTestMode)
        XCTAssertTrue(AdUnitSelection.undetermined.isTestMode)
        XCTAssertFalse(AdUnitSelection.production.isTestMode)
    }

    func testDebugBuildAlwaysUsesDemoUnits() {
        XCTAssertEqual(select(debug: true, receipt: "receipt", store: .production), .demo)
    }

    func testReleaseSimulatorUsesDemoUnits() {
        // CI hang tests: Release configuration on the simulator, no TestFlight receipt.
        XCTAssertEqual(select(simulator: true, receipt: nil, store: nil), .demo)
        XCTAssertEqual(select(simulator: true, receipt: "receipt", store: .production), .demo)
    }

    func testEmbeddedMobileProvisionUsesDemoUnits() {
        XCTAssertEqual(select(provision: true, receipt: "receipt", store: .production), .demo)
    }

    func testSandboxReceiptWithoutStoreEnvironmentUsesDemoUnits() {
        XCTAssertEqual(select(receipt: "sandboxReceipt"), .demo)
    }

    func testSandboxStoreEnvironmentWithoutReceiptUsesDemoUnits() {
        XCTAssertEqual(select(store: .sandbox), .demo)
    }

    func testXcodeStoreEnvironmentUsesDemoUnits() {
        XCTAssertEqual(select(store: .xcode), .demo)
    }

    func testProductionStoreEnvironmentWithoutReceiptUsesProductionUnits() {
        XCTAssertEqual(select(store: .production), .production)
    }

    func testAppStoreReceiptWithoutStoreEnvironmentUsesProductionUnits() {
        XCTAssertEqual(select(receipt: "receipt"), .production)
    }

    func testProductionStoreEnvironmentWinsOverSandboxReceipt() {
        XCTAssertEqual(select(receipt: "sandboxReceipt", store: .production), .production)
    }

    func testSandboxStoreEnvironmentWinsOverAppStoreReceipt() {
        XCTAssertEqual(select(receipt: "receipt", store: .sandbox), .demo)
    }

    func testReleaseDeviceWithNoSignalsIsUndetermined() {
        XCTAssertEqual(select(), .undetermined)
        XCTAssertEqual(select(receipt: ""), .undetermined)
        XCTAssertEqual(select(receipt: "other"), .undetermined)
    }

    func testAppStoreReleaseDeviceIsProduction() {
        XCTAssertEqual(
            select(receipt: "receipt", store: .production),
            .production
        )
    }

    func testTestFlightReleaseDeviceIsDemo() {
        XCTAssertEqual(
            select(receipt: "sandboxReceipt", store: .sandbox),
            .demo
        )
    }

    private func select(
        debug: Bool = false,
        simulator: Bool = false,
        provision: Bool = false,
        receipt: String? = nil,
        store: AdStoreEnvironment? = nil
    ) -> AdUnitSelection {
        AdUnitSelection.select(
            in: AdInstallContext(
                isDebugBuild: debug,
                isSimulator: simulator,
                hasEmbeddedMobileProvision: provision,
                receiptFileName: receipt,
                storeEnvironment: store
            )
        )
    }
}
