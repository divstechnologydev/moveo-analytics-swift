//
//  MoveoOneService.swift
//  Moveo (iOS)
//
//  Created by Vladimir Jeftovic on 16.11.23..
//

import Foundation

 @available(iOS 15.0, *)
protocol MoveoOneServicable {
     func storeAnalyticsEvent(payload: MoveoOneAnalyticsRequest) async -> Result<SaveDataResponse, MoveoOneRequestError>
     func storeAnalyticsSyncEvent(payload: MoveoOneAnalyticsRequest) async -> Result<MoveoOneAnalyticsResponse, MoveoOneRequestError>
     func predict(modelId: String, payload: MoveoOnePredictionRequest, timeoutMs: Int) async -> Result<MoveoOnePredictionResponse, MoveoOneRequestError>
     func logPredictionLatency(payload: MoveoOneLatencyRequest) async -> Result<MoveoOneLatencyResponse, MoveoOneRequestError>
 }

@available(iOS 15.0, *)
struct MoveoOneService: MoveoOneHTTPClient, MoveoOneServicable {
    let session: URLSession
    /// The SDK instance these requests are sent for: the source of the Token and of logging.
    let sdk: MoveoOne
    
    func log(msg: Any) {
        sdk.log(msg: msg)
    }
    
    func storeAnalyticsEvent(payload: MoveoOneAnalyticsRequest) async -> Result<SaveDataResponse, MoveoOneRequestError> {
        return await sendRequest(endpoint: MoveoOneEnpoints.analyticsEvent(token: sdk.getToken(), parameters: payload.dictionary ?? [String: Any] ()), responseModel: SaveDataResponse.self)
    }
    
    func storeAnalyticsSyncEvent(payload: MoveoOneAnalyticsRequest) async -> Result<MoveoOneAnalyticsResponse, MoveoOneRequestError> {
        return await sendRequest(endpoint: MoveoOneEnpoints.analyticsSyncEvent(token: sdk.getToken(), parameters: payload.dictionary ?? [String: Any] ()), responseModel: MoveoOneAnalyticsResponse.self)
    }
    
    func predict(modelId: String, payload: MoveoOnePredictionRequest, timeoutMs: Int) async -> Result<MoveoOnePredictionResponse, MoveoOneRequestError> {
        return await sendPredictionRequest(endpoint: MoveoOneEnpoints.predict(token: sdk.getToken(), modelId: modelId, parameters: payload.dictionary ?? [String: Any]()), responseModel: MoveoOnePredictionResponse.self, timeoutMs: timeoutMs)
    }
    
    func logPredictionLatency(payload: MoveoOneLatencyRequest) async -> Result<MoveoOneLatencyResponse, MoveoOneRequestError> {
        return await sendRequest(endpoint: MoveoOneEnpoints.predictionLatency(token: sdk.getToken(), parameters: payload.dictionary ?? [String: Any]()), responseModel: MoveoOneLatencyResponse.self)
    }
}
