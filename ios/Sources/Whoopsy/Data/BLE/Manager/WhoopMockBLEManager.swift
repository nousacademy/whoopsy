import Foundation

/// High-fidelity WHOOP hardware simulator for SwiftUI Previews, unit testing, and device-free demonstration.
public final class WhoopMockBLEManager: @unchecked Sendable {
    private var isSimulating = false
    private var timer: Timer?
    private let queue = DispatchQueue(label: "org.whoopsy.mockble.queue")

    // Keyed by subscriber, for the same reason as `WhoopBLEManager`'s: a single stored continuation
    // is overwritten by each new reader of the stream, silently orphaning the one before it. The mock
    // is what Previews and the test runner drive, so a bug here reads as a bug in the real manager.
    private let continuationLock = NSLock()
    private var deviceContinuations: [UUID: AsyncStream<WhoopDevice>.Continuation] = [:]
    private var telemetryContinuations: [UUID: AsyncStream<BiometricSample>.Continuation] = [:]
    private var motionContinuations: [UUID: AsyncStream<MotionBatch>.Continuation] = [:]
    private var stepCounterContinuations: [UUID: AsyncStream<StepCounterSample>.Continuation] = [:]
    private var historicalTelemetryContinuations: [UUID: AsyncStream<BiometricSample>.Continuation] = [:]
    private var discoveredContinuations: [UUID: AsyncStream<[WhoopDevice]>.Continuation] = [:]

    private var currentDevice: WhoopDevice
    private var discoveredStraps: [WhoopDevice] = []
    private var selectedStrapValue: StrapSelection?

    public init() {
        self.currentDevice = WhoopDevice(
            id: "MOCK-STRAP-4-0-DEVICE",
            name: "Strap 4.0 (Simulated)",
            hardwareGeneration: .whoop4,
            batteryPercentage: 88,
            connectionState: .connected,
            isOnBody: true,
            isCharging: false,
            firmwareVersion: "41.14.2.0",
            serialNumber: "WP4-984210",
            signalStrengthRssi: -58
        )
    }

    public var deviceStream: AsyncStream<WhoopDevice> {
        AsyncStream { continuation in
            let id = UUID()
            continuationLock.lock()
            deviceContinuations[id] = continuation
            continuationLock.unlock()
            continuation.yield(currentDevice)
            continuation.onTermination = { [weak self] _ in
                self?.removeDeviceContinuation(id)
            }
        }
    }

    /// Two simulated straps, so the Device page's list has something to draw in Previews.
    ///
    /// **A mock with one strap would exercise none of the feature's interesting states** — the
    /// selected row, the unselected rows, and the list reordering when the choice changes. The two
    /// differ in model and signal so the ordering rule is visible rather than inferred.
    public var mockStraps: [WhoopDevice] {
        [
            WhoopDevice(
                id: "MOCK-STRAP-5-0-DEVICE",
                name: "Strap 5.0 (Simulated)",
                hardwareGeneration: .whoop5,
                batteryPercentage: 64,
                connectionState: .disconnected,
                isOnBody: true,
                isCharging: false,
                firmwareVersion: "50.42.1.0",
                serialNumber: "WP5-112358",
                signalStrengthRssi: -72),
            WhoopDevice(
                id: "MOCK-STRAP-4-0-DEVICE",
                name: "Strap 4.0 (Simulated)",
                hardwareGeneration: .whoop4,
                batteryPercentage: 88,
                connectionState: .disconnected,
                isOnBody: true,
                isCharging: false,
                firmwareVersion: "41.14.2.0",
                serialNumber: "WP4-984210",
                signalStrengthRssi: -58)
        ]
    }

    public var discoveredStrapsStream: AsyncStream<[WhoopDevice]> {
        AsyncStream { continuation in
            let id = UUID()
            continuationLock.lock()
            discoveredContinuations[id] = continuation
            let snapshot = discoveredStraps
            continuationLock.unlock()
            continuation.yield(snapshot)
            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                self.continuationLock.lock()
                self.discoveredContinuations[id] = nil
                self.continuationLock.unlock()
            }
        }
    }

    private func publishDiscoveredStraps() {
        continuationLock.lock()
        let snapshot = StrapSelectionPolicy.ordered(
            discoveredStraps, selectedId: selectedStrapValue?.id)
        let targets = Array(discoveredContinuations.values)
        continuationLock.unlock()
        for target in targets { target.yield(snapshot) }
    }

    public var liveTelemetryStream: AsyncStream<BiometricSample> {
        AsyncStream { continuation in
            let id = UUID()
            continuationLock.lock()
            telemetryContinuations[id] = continuation
            continuationLock.unlock()
            continuation.onTermination = { [weak self] _ in
                self?.removeTelemetryContinuation(id)
            }
            // Guarded by `isSimulating`, so a second subscriber attaches to the running generator
            // rather than starting a second one. That guard is what makes the multicast work here:
            // before it, this call was also what made the *first* subscriber's stream live.
            self.startGeneratingMockTelemetry()
        }
    }

    /// Empty, deliberately.
    ///
    /// The mock generates heart rate, battery and device state; it does **not** generate motion, and
    /// it must not start. A synthetic waveform would be a fabricated step count on every simulator
    /// run — the exact class of invented measurement this app's absence rules exist to forbid — and
    /// it would also make the pedometer look exercised when what it needs is a capture. The stream is
    /// registered and pruned like its siblings so `TrackStepsUseCase` behaves identically under the
    /// mock, and simply never receives a batch.
    public var motionStream: AsyncStream<MotionBatch> {
        AsyncStream { continuation in
            let id = UUID()
            continuationLock.lock()
            motionContinuations[id] = continuation
            continuationLock.unlock()
            continuation.onTermination = { [weak self] _ in
                self?.removeMotionContinuation(id)
            }
        }
    }

    /// Empty, deliberately — the mock has no flash to drain.
    ///
    /// `WhoopBLEDeviceRepositoryImpl.requestHistoricalSync` refuses in mock mode with
    /// `noCommandPath`, and nothing here ever yields into this stream, so a consumer attached to it
    /// during a simulated sync waits for a signal that never comes. `SyncHistoricalDataUseCase` is
    /// written so that is harmless: the drain call throws first and the consumer is cancelled — but a
    /// mock that fabricated drained records would be inventing history, which is the fabrication class
    /// this app forbids outright.
    public var historicalTelemetryStream: AsyncStream<BiometricSample> {
        AsyncStream { continuation in
            let id = UUID()
            continuationLock.lock()
            historicalTelemetryContinuations[id] = continuation
            continuationLock.unlock()
            continuation.onTermination = { [weak self] _ in
                self?.removeHistoricalTelemetryContinuation(id)
            }
        }
    }

    private func removeHistoricalTelemetryContinuation(_ id: UUID) {
        continuationLock.lock()
        historicalTelemetryContinuations[id] = nil
        continuationLock.unlock()
    }

    /// Empty, deliberately — the mock has no flash to drain and no pedometer counter.
    ///
    /// `motionStream`'s rule, applied to the other step source: a synthetic counter would be a
    /// fabricated step total on every simulator run. The stream is registered and pruned like its
    /// siblings so `TrackStepsUseCase` behaves identically under the mock, and simply never receives
    /// a sample.
    public var stepCounterStream: AsyncStream<StepCounterSample> {
        AsyncStream { continuation in
            let id = UUID()
            continuationLock.lock()
            stepCounterContinuations[id] = continuation
            continuationLock.unlock()
            continuation.onTermination = { [weak self] _ in
                self?.removeStepCounterContinuation(id)
            }
        }
    }

    private func removeStepCounterContinuation(_ id: UUID) {
        continuationLock.lock()
        stepCounterContinuations[id] = nil
        continuationLock.unlock()
    }

    private func removeMotionContinuation(_ id: UUID) {
        continuationLock.lock()
        motionContinuations[id] = nil
        continuationLock.unlock()
    }

    private func removeDeviceContinuation(_ id: UUID) {
        continuationLock.lock()
        deviceContinuations[id] = nil
        continuationLock.unlock()
    }

    private func removeTelemetryContinuation(_ id: UUID) {
        continuationLock.lock()
        telemetryContinuations[id] = nil
        continuationLock.unlock()
    }

    private func yieldDevice(_ device: WhoopDevice) {
        continuationLock.lock()
        let targets = Array(deviceContinuations.values)
        continuationLock.unlock()
        for continuation in targets { continuation.yield(device) }
    }

    private func yieldTelemetry(_ sample: BiometricSample) {
        continuationLock.lock()
        let targets = Array(telemetryContinuations.values)
        continuationLock.unlock()
        for continuation in targets { continuation.yield(sample) }
    }

    public func startScanning() {
        currentDevice = WhoopDevice(
            id: currentDevice.id,
            name: currentDevice.name,
            hardwareGeneration: currentDevice.hardwareGeneration,
            batteryPercentage: currentDevice.batteryPercentage,
            connectionState: .connected,
            isOnBody: currentDevice.isOnBody,
            isCharging: currentDevice.isCharging,
            firmwareVersion: currentDevice.firmwareVersion,
            serialNumber: currentDevice.serialNumber,
            signalStrengthRssi: currentDevice.signalStrengthRssi
        )
        yieldDevice(currentDevice)
    }

    public func stopScanning() {}

    /// The mock's "radio": the two simulated straps appear at once. No auto-connect — this is the
    /// list mode, and the tap is what moves the simulated link.
    public func startDiscovery() {
        continuationLock.lock()
        discoveredStraps = mockStraps
        continuationLock.unlock()
        publishDiscoveredStraps()
    }

    public func stopDiscovery() {}

    public func selectedStrap() -> StrapSelection? {
        continuationLock.lock()
        defer { continuationLock.unlock() }
        return selectedStrapValue
    }

    @discardableResult
    public func selectStrap(_ deviceId: String) -> Bool {
        guard let strap = mockStraps.first(where: { $0.id == deviceId }) else { return false }
        currentDevice = WhoopDevice(
            id: strap.id,
            name: strap.name,
            hardwareGeneration: strap.hardwareGeneration,
            batteryPercentage: strap.batteryPercentage,
            connectionState: .connected,
            isOnBody: strap.isOnBody,
            isCharging: false,
            firmwareVersion: strap.firmwareVersion,
            serialNumber: strap.serialNumber,
            signalStrengthRssi: strap.signalStrengthRssi)
        yieldDevice(currentDevice)
        continuationLock.lock()
        selectedStrapValue = StrapSelection(id: strap.id, name: strap.name)
        discoveredStraps = StrapSelectionPolicy.merged(discoveredStraps, with: strap)
        continuationLock.unlock()
        publishDiscoveredStraps()
        return true
    }

    /// The mock has no link that can drop and no process that can be suspended, so there is nothing
    /// for a foreground re-arm to do. It stays a no-op rather than `startScanning()`: the mock's
    /// "scan" is what marks the simulated strap connected, and re-running it on every foreground would
    /// re-announce a link the user had explicitly disconnected.
    public func rearmConnection() {}

    public func connect(to deviceId: String) {
        startScanning()
    }

    public func disconnect() {
        currentDevice = WhoopDevice(
            id: currentDevice.id,
            name: currentDevice.name,
            connectionState: .disconnected
        )
        yieldDevice(currentDevice)
        stopGenerating()
    }

    public func getCurrentDevice() -> WhoopDevice? {
        currentDevice
    }

    /// No wire, so nothing to reboot — and it **fails rather than pretending**, on the same rule the
    /// real implementation follows: a command that was never sent must never read as one that was.
    public func rebootStrap() async throws {
        throw WhoopSyncError.noCommandPath(generation: "simulator")
    }

    public func startGeneratingMockTelemetry() {
        guard !isSimulating else { return }
        isSimulating = true

        Task { [weak self] in
            var phase: Double = 0.0
            var baseHR = 62.0

            while let self = self, self.isSimulating {
                phase += 0.1
                // Circadian & respiratory sinus arrhythmia variation (58 - 76 BPM)
                let hrVariation = sin(phase) * 6.0 + Double.random(in: -2.0...2.0)
                let currentHR = Int(max(45, min(180, (baseHR + hrVariation).rounded())))

                // R-R interval corresponding to instantaneous HR in ms
                let rrMs = (60.0 / Double(currentHR)) * 1000.0 + Double.random(in: -15.0...15.0)

                // Micro accelerometer noise
                let ax = Double.random(in: -0.05...0.05)
                let ay = Double.random(in: -0.05...0.05)
                let az = 1.0 + Double.random(in: -0.05...0.05)

                let tempC = 36.5 + sin(phase * 0.2) * 0.2
                let spo2 = Double.random(in: 97.5...99.5)

                let sample = BiometricSample(
                    timestamp: Date(),
                    heartRate: currentHR,
                    rrIntervalsMs: [rrMs],
                    accelerometerX: ax,
                    accelerometerY: ay,
                    accelerometerZ: az,
                    skinTemperatureCelsius: tempC,
                    spO2Percentage: spo2,
                    isOnBody: true,
                    isCharging: false
                )

                self.yieldTelemetry(sample)

                try? await Task.sleep(nanoseconds: 1_000_000_000) // 1 Hz stream
            }
        }
    }

    public func stopGenerating() {
        isSimulating = false
    }
}
