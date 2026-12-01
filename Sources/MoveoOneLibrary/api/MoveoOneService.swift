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
    
    /// Fetches the Remote Config of the Organization `token` belongs to. The
    /// Token is passed in, not read from the SDK, so the answer is known to
    /// belong to it even if the SDK has moved to another Token meanwhile.
    func fetchRemoteConfig(token: String) async -> Result<RemoteConfig, RemoteConfigFetchFailure> {
        let endpoint = MoveoOneEnpoints.remoteConfig(token: token)
        var urlComponents = URLComponents()
        urlComponents.scheme = endpoint.scheme
        urlComponents.host = endpoint.host
        urlComponents.path = endpoint.path
        urlComponents.queryItems = endpoint.queryParameters
        
        guard let url = urlComponents.url else {
            return .failure(.noResponse)
        }
        
        var request = URLRequest(url: url)
        request.httpMethod = endpoint.method.rawValue
        request.allHTTPHeaderFields = endpoint.header
        request.timeoutInterval = RemoteConfig.fetchTimeout
        
        do {
            let (data, response) = try await session.data(for: request, delegate: nil)
            
            log(msg: request.cURLMoveoOne())
            
            guard let response = response as? HTTPURLResponse else {
                return .failure(.noResponse)
            }
            guard response.statusCode == 200 else {
                return .failure(.status(response.statusCode))
            }
            guard let remoteConfig = RemoteConfig(responseBody: data) else {
                return .failure(.undecodableBody)
            }
            return .success(remoteConfig)
        } catch {
            return .failure(.noResponse)
        }
    }
}
