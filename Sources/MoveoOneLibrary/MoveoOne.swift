//
//  MoveoOne.swift
//  Moveo (iOS)
//
//  Created by Vladimir Jeftovic on 15.11.23..
//

import Foundation


@available(iOS 15.0, *)
public final class MoveoOne: @unchecked Sendable {
    public static let instance: MoveoOne = MoveoOne()
    
    private var buffer: [MoveoOneEntity] = [MoveoOneEntity]()
    
    private var flushTimer: Timer? = nil
    private var started: Bool = false
    private var context: String = ""
    private var sessionId: String = ""
    
    private var customPush = false
    
    /// The Token in use, and the value in effect for each setting the Remote
    /// Config covers, read at each use.
    private let effectiveValues = EffectiveValues()
    
    private let formatter = DateFormatter()
    
    /// The network session every request goes through. Integrators always get
    /// `URLSession.shared` via `instance`; tests construct the SDK with a substitute.
    private let session: URLSession
    
    private var service: MoveoOneService {
        MoveoOneService(session: session, sdk: self)
    }
    
    /// How long after a failed Remote Config fetch its one retry is made.
    /// Fixed for Integrators; tests construct the SDK with a shorter one.
    private let remoteConfigRetryDelay: TimeInterval
    
    init(session: URLSession = .shared, remoteConfigRetryDelay: TimeInterval = 5) {
        self.session = session
        self.remoteConfigRetryDelay = remoteConfigRetryDelay
        formatter.dateFormat = "SSS"
    }
    
    /// Sets the Token the SDK identifies itself with, with Remote Config on.
    public func initialize(token: String) {
        initialize(token: token, remoteConfigEnabled: true)
    }

    /// Sets the Token the SDK identifies itself with, and turns Remote Config
    /// on or off. With it off the SDK never asks for the Organization's
    /// Remote Config, and only Options and built-in defaults apply.
    public func initialize(token: String, remoteConfigEnabled: Bool) {
        let dropped = effectiveValues.use(token: token, remoteConfigEnabled: remoteConfigEnabled)
        if !remoteConfigEnabled {
            log(msg: "Remote Config is off")
        }
        if dropped {
            log(msg: "Remote Config dropped")
            logEffectiveValues()
        }
        fetchRemoteConfig(token: token, retryingOnce: true)
    }
    
    /// Starts a background fetch of the Remote Config for `token`, unless
    /// there is nothing to fetch: Remote Config is off, or the Token is empty,
    /// is no longer the one in use, or already has its Remote Config. Nothing
    /// waits for the fetch.
    private func fetchRemoteConfig(token: String, retryingOnce: Bool) {
        guard !token.isEmpty, effectiveValues.awaitsRemoteConfig(forToken: token) else { return }
        let service = self.service
        Task {
            switch await service.fetchRemoteConfig(token: token) {
            case .success(let remoteConfig):
                if self.effectiveValues.apply(remoteConfig, fetchedForToken: token) {
                    self.log(msg: "Remote Config version \(remoteConfig.version) received")
                    self.logEffectiveValues()
                }
            case .failure(let failure):
                self.log(msg: "Remote Config fetch failed: \(failure.logDescription)")
                guard retryingOnce, failure.mayPassOnRetry else { return }
                try? await Task.sleep(nanoseconds: UInt64(self.remoteConfigRetryDelay * 1_000_000_000))
                self.fetchRemoteConfig(token: token, retryingOnce: false)
            }
        }
    }
    
    /// Logs each effective value and where it comes from.
    private func logEffectiveValues() {
        for line in effectiveValues.logDescription {
            log(msg: line)
        }
    }
    
    public func getToken() -> String {
        return effectiveValues.token
    }
    
    /// Turns the SDK's console log on or off. Off unless set. A value set in
    /// the Organization's Remote Config is used in preference to this one.
    public func setLogging(enabled: Bool) {
        effectiveValues.setLoggingOption(enabled: enabled)
        logEffectiveValues()
    }
    
    /// Sets the flush interval in whole seconds: how long buffered events
    /// wait before they are sent. 10 seconds unless set. A value set in the
    /// Organization's Remote Config is used in preference to this one.
    /// Applies from the next time the flush timer is scheduled.
    public func setFlushInterval(interval: Int) {
        effectiveValues.setFlushIntervalOption(seconds: interval)
        logEffectiveValues()
    }
    
    /// Sets the predict timeout in milliseconds: the longest `predict` waits
    /// for data from the server. Allowed range 100 to 5000; a value outside it
    /// is clamped to the nearest limit. Applies from the next `predict` call.
    public func setPredictTimeout(timeoutMs: Int) {
        let applied = effectiveValues.setPredictTimeoutOption(ms: timeoutMs)
        if applied != timeoutMs {
            log(msg: "predict timeout: requested \(timeoutMs) ms is outside the allowed range, applied \(applied) ms")
        }
        logEffectiveValues()
    }
    
    /// Sets the max buffer size: the number of buffered events at which a
    /// flush is forced. Allowed range 10 to 5000; a value outside it is
    /// clamped to the nearest limit. Applies from the next tracked event.
    public func setMaxBufferSize(size: Int) {
        let applied = effectiveValues.setMaxBufferSizeOption(events: size)
        if applied != size {
            log(msg: "max buffer size: requested \(size) events is outside the allowed range, applied \(applied) events")
        }
        logEffectiveValues()
    }
    
    public func isCustomFlush() -> Bool {
        return self.customPush
    }
    
    /// Turns latency tracking on or off: whether a prediction latency report
    /// is sent after each `predict`. On unless set. A value set in the
    /// Organization's Remote Config is used in preference to this one.
    public func calculateLatency(enabled: Bool) {
        effectiveValues.setLatencyTrackingOption(enabled: enabled)
        logEffectiveValues()
    }
    
    public func start(context: String, metadata: [String: String]?) {
        log(msg: "start")
        if !self.started {
            self.flushOrRecord(isStopOrStart: true)
            self.started = true
            self.context = context
            self.verifyContext(context: context)
            self.sessionId = "sid_" + UUID().uuidString
            
            var updatedMetadata = metadata ?? [:]
            updatedMetadata["libVersion"] = Constants.libVersion
            
            self.addEventToBuffer(context: self.context, type: Constants.MoveoOneEventType.start_session, prop: [:], sessionId: self.sessionId, meta: updatedMetadata)
            self.flushOrRecord(isStopOrStart: false)
        }
    }
    
    public func track(context: String, moveoOneData: MoveoOneData) {
        log(msg: "track")
        var properties: [String: String] = [:]
        properties["sg"] = moveoOneData.semanticGroup
        properties["eID"] = moveoOneData.id
        //properties["eA"] = moveoOneData.action.rawValue
        properties["eA"] = moveoOneData.action.normalized.rawValue
        properties["eT"] = moveoOneData.type.rawValue
        if let stringValue = moveoOneData.value as? String {
            properties["eV"] = stringValue
        } else if let stringArray = moveoOneData.value as? [String] {
            properties["eV"] = stringArray.joined(separator: ",")
        } else if let intValue = moveoOneData.value as? Int {
            properties["eV"] = String(intValue)
        } else if let doubleValue = moveoOneData.value as? Double {
            properties["eV"] = String(doubleValue)
        } else {
            properties["eV"] = "-"
        }

        track(context: context, properties: properties, metadata: moveoOneData.metadata ?? [:])
    }
    
    public func tick (moveoOneData: MoveoOneData) {
        log(msg: "tick")
        var properties: [String: String] = [:]
        properties["sg"] = moveoOneData.semanticGroup
        properties["eID"] = moveoOneData.id
        //properties["eA"] = moveoOneData.action.rawValue
        properties["eA"] = moveoOneData.action.normalized.rawValue

        properties["eT"] = moveoOneData.type.rawValue
        if let stringValue = moveoOneData.value as? String {
            properties["eV"] = stringValue
        } else if let stringArray = moveoOneData.value as? [String] {
            properties["eV"] = stringArray.joined(separator: ",")
        } else if let intValue = moveoOneData.value as? Int {
            properties["eV"] = String(intValue)
        } else if let doubleValue = moveoOneData.value as? Double {
            properties["eV"] = String(doubleValue)
        } else {
            properties["eV"] = "-"
        }
        
        tick(properties: properties, metadata: moveoOneData.metadata ?? [:])
    }
    
    public func updateSessionMetadata(metadata: [String: String]) {
        log(msg: "update session metadata")
        if self.started {
            self.addEventToBuffer(context: self.context, type: Constants.MoveoOneEventType.update_metadata, prop: [:], sessionId: self.sessionId, meta: metadata)
            self.flushOrRecord(isStopOrStart: false)
        }
    }
    
    public func updateAdditionalMetadata(additionalMeta: [String: String]) {
        log(msg: "update additional metadata")
        if self.started {
            self.addEventToBufferWithAdditionalMeta(context: self.context, type: Constants.MoveoOneEventType.update_metadata, prop: [:], sessionId: self.sessionId, meta: [:], additionalMeta: additionalMeta)
            self.flushOrRecord(isStopOrStart: false)
        }
    }
    
    private func track(context: String, properties: [String: String], metadata: [String: String]) {
        if !self.started {
            self.start(context: context, metadata: metadata)
        }
        self.verifyContext(context: context)
        self.verifyProps(props: properties)
        self.addEventToBuffer(context: context, type: Constants.MoveoOneEventType.track, prop: properties, sessionId: self.sessionId, meta: metadata)
        self.flushOrRecord(isStopOrStart: false)
    }
    
    private func tick(properties: [String: String], metadata: [String: String]) {
        if self.context == "" {
            self.verifyContext(context: context)
            self.start(context: context, metadata: metadata)
        }
        self.verifyProps(props: properties)
        self.addEventToBuffer(context: self.context, type: Constants.MoveoOneEventType.track, prop: properties, sessionId: self.sessionId, meta: metadata)
        self.flushOrRecord(isStopOrStart: false)
    }
    
    
    private func flushOrRecord(isStopOrStart: Bool) {
        if !customPush {
            if buffer.count >= effectiveValues.maxBufferSize || isStopOrStart {
                flush()
            } else {
                if flushTimer == nil {
                    setFlushTimeout()
                }
            }
        }
    }
    
    private func addEventToBuffer(context: String, type: Constants.MoveoOneEventType, prop: [String: String], sessionId: String, meta: [String: String]) {
        let now = Date.now
        self.buffer.append(
            MoveoOneEntity(
                c: context,
                type: type,
                t: Int(now.timeIntervalSince1970)*1000 + (Int(formatter.string(from: now)) ?? 0),
                prop: prop,
                meta: meta,
                sId: sessionId
            )
        )
    }
    
    private func addEventToBufferWithAdditionalMeta(context: String, type: Constants.MoveoOneEventType, prop: [String: String], sessionId: String, meta: [String: String], additionalMeta: [String: String]) {
        let now = Date.now
        self.buffer.append(
            MoveoOneEntity(
                c: context,
                type: type,
                t: Int(now.timeIntervalSince1970)*1000 + (Int(formatter.string(from: now)) ?? 0),
                prop: prop,
                meta: meta,
                sId: sessionId,
                additionalMeta: additionalMeta
            )
        )
    }
    
    private func flush() {
        if !customPush {
            log(msg: "flush")
            self.clearFlushTimeout()
            if self.buffer.count > 0 {
                let dataToSend = buffer.map { originalEntity in
                    return MoveoOneEntity(
                        c: originalEntity.c,
                        type: originalEntity.type,
                        t: originalEntity.t,
                        prop: originalEntity.prop,
                        meta: originalEntity.meta,
                        sId: originalEntity.sId,
                        additionalMeta: originalEntity.additionalMeta
                    )
                }
                
                let actor = sendDataActor()
                let service = self.service
                Task {
                    await actor.sendDataToServer(service: service, dataToSend: dataToSend)
                }
                self.buffer.removeAll()
                
            }
        }
    }
    
    private func customFlush() -> [MoveoOneEntity] {
        if customPush {
            if self.buffer.count > 0 {
                let dataToSend = buffer.map { originalEntity in
                    return MoveoOneEntity(
                        c: originalEntity.c,
                        type: originalEntity.type,
                        t: originalEntity.t,
                        prop: originalEntity.prop,
                        meta: originalEntity.meta,
                        sId: originalEntity.sId,
                        additionalMeta: originalEntity.additionalMeta
                    )
                }
                self.buffer.removeAll()
                return dataToSend
            } else {
                return []
            }
        } else {
            return []
        }
    }
    
    @available(iOS 15.0, *)
    private actor sendDataActor {
        func sendDataToServer(service: MoveoOneService, dataToSend: [MoveoOneEntity]) async {
            let result = await service.storeAnalyticsEvent(payload: MoveoOneAnalyticsRequest(events: dataToSend))
            switch result {
            case .success(let response):
                service.log(msg: response)
            case .failure(let error):
                service.log(msg: error)
            }
        }
    }
    
    
    private func setFlushTimeout() {
        log(msg: "setting flush timeout")
        flushTimer = Timer.scheduledTimer(withTimeInterval: effectiveValues.flushInterval, repeats: false) { timer in
            self.flush()
        }
    }
    
    private func clearFlushTimeout() {
        self.flushTimer?.invalidate()
        self.flushTimer = nil
    }
    
    
    private func verifyContext(context: String) {
        
    }
    
    private func verifyProps(props: [String: String]) {
        
    }
    
    public func log(msg: Any) {
        if effectiveValues.loggingEnabled {
            print("MoveoOne -> ", msg)
        }
    }
    
    public func isStarted() -> Bool {
        return self.started
    }
    
    public func getContext() -> String {
        return self.context
    }
    
    
    @available(iOS 15.0, *)
    public func predict(modelId: String) async -> Result<MoveoOnePredictionResponse, MoveoOneRequestError> {
        // Validate modelId
        guard !modelId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            let errorResponse = MoveoOnePredictionResponse(
                success: false,
                status: "invalid_model_id",
                message: "Model ID is required and must be a non-empty string"
            )
            return .success(errorResponse)
        }
        
        // Check if MoveoOne is started
        guard self.started else {
            let errorResponse = MoveoOnePredictionResponse(
                success: false,
                status: "not_initialized",
                message: "MoveoOne must be started before using predict method. Call start() first."
            )
            return .success(errorResponse)
        }
        
        // Check if sessionId exists
        guard !self.sessionId.isEmpty else {
            let errorResponse = MoveoOnePredictionResponse(
                success: false,
                status: "no_session",
                message: "No active session found. Please ensure MoveoOne is properly started."
            )
            return .success(errorResponse)
        }
        
        // Create prediction request with current buffer events and session ID
        let predictionRequest = MoveoOnePredictionRequest(
            events: self.buffer,
            session_id: self.sessionId
        )
        
        // Read once, so the latency report states what this call was sent with.
        let used = effectiveValues.valuesForOnePredict
        
        // Record start time for latency calculation
        let startTime = CFAbsoluteTimeGetCurrent()
        
        // Send prediction request asynchronously
        let predicionActor = predictionActor()
        let result = await predicionActor.sendPredictionRequest(service: self.service, modelId: modelId.trimmingCharacters(in: .whitespacesAndNewlines), payload: predictionRequest, timeoutMs: used.timeoutMs)
        
        // Calculate latency and send latency data asynchronously if enabled
        if effectiveValues.latencyTrackingEnabled {
            let endTime = CFAbsoluteTimeGetCurrent()
            let totalExecutionTimeMs = Int((endTime - startTime) * 1000)
            
            // Send latency data asynchronously without blocking the response
            Task {
                await self.sendLatencyDataAsync(
                    modelId: modelId.trimmingCharacters(in: .whitespacesAndNewlines),
                    sessionId: self.sessionId,
                    totalExecutionTimeMs: totalExecutionTimeMs,
                    predictTimeoutMs: used.timeoutMs,
                    remoteConfigVersion: used.remoteConfigVersion,
                    result: result
                )
            }
        }
        
        return result
    }
    
    @available(iOS 15.0, *)
    private actor predictionActor {
        func sendPredictionRequest(service: MoveoOneService, modelId: String, payload: MoveoOnePredictionRequest, timeoutMs: Int) async -> Result<MoveoOnePredictionResponse, MoveoOneRequestError> {
            return await service.predict(modelId: modelId, payload: payload, timeoutMs: timeoutMs)
        }
    }
    
    @available(iOS 15.0, *)
    private func sendLatencyDataAsync(
        modelId: String,
        sessionId: String,
        totalExecutionTimeMs: Int,
        predictTimeoutMs: Int,
        remoteConfigVersion: Int,
        result: Result<MoveoOnePredictionResponse, MoveoOneRequestError>
    ) async {
        // Create latency request
        let latencyRequest = MoveoOneLatencyRequest(
            model_id: modelId,
            session_id: sessionId,
            client: "swift", // Swift client identifier
            total_execution_time_ms: totalExecutionTimeMs,
            latency_data: [
                "predict_timeout_ms": String(predictTimeoutMs),
                "remote_config_version": String(remoteConfigVersion),
            ]
        )
        
        // Send latency data asynchronously
        let latencyActor = latencyActor()
        await latencyActor.sendLatencyData(service: self.service, payload: latencyRequest)
    }
    
    @available(iOS 15.0, *)
    private actor latencyActor {
        func sendLatencyData(service: MoveoOneService, payload: MoveoOneLatencyRequest) async {
            let result = await service.logPredictionLatency(payload: payload)
            switch result {
            case .success(let response):
                service.log(msg: "Latency data sent successfully: \(response)")
            case .failure(let error):
                service.log(msg: "Failed to send latency data: \(error)")
            }
        }
    }
}
