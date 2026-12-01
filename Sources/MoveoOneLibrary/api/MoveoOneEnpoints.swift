//
//  MoveoOneEnpoints.swift
//  Moveo (iOS)
//
//  Created by Vladimir Jeftovic on 16.11.23..
//

import Foundation

enum MoveoOneEnpoints {
    case analyticsEvent(token: String, parameters: [String: Any])
    case analyticsSyncEvent(token: String, parameters: [String: Any])
    case predict(token: String, modelId: String, parameters: [String: Any])
    case predictionLatency(token: String, parameters: [String: Any])
    case remoteConfig(token: String)
    
    var token: String {
        switch self {
        case .analyticsEvent(let token, _), .analyticsSyncEvent(let token, _), .predict(let token, _, _), .predictionLatency(let token, _):
            return token
        case .remoteConfig(let token):
            return token
        }
    }
}

extension MoveoOneEnpoints: MoveoOneEndpoint {
    var path: String {
        switch self {
        case .predict, .predictionLatency:
            return pathValue // Dolphin service has different URL structure
        default:
            return "/api/" + pathValue
        }
    }
    
    var pathValue: String {
        switch self {
        case .analyticsEvent:
            return "analytic/event"
        case .analyticsSyncEvent:
            return "analytic/event-sync"
        case .predict(_, let modelId, _):
            return "/api/models/\(modelId)/predict"
        case .predictionLatency:
            return "/api/prediction-latency"
        case .remoteConfig:
            return "remote-config"
        }
    }

    var method: RequestMethod {
        switch self {
        case .analyticsEvent, .analyticsSyncEvent, .predict, .predictionLatency:
            return .post
        case .remoteConfig:
            return .get
        }
    }

    var header: [String: String]? {
        switch self {
        default:
            return [
                "Authorization": "\(token)",
                "Content-Type": "application/json;charset=utf-8"
            ]
        }
    }
    
    var body: [String: Any]? {
        switch self {
        case .analyticsEvent(_, let parameters), .analyticsSyncEvent(_, let parameters), .predict(_, _, let parameters), .predictionLatency(_, let parameters):
            return parameters
        default:
            return nil
        }
    }
    
    var host: String {
        switch self {
        case .predict, .predictionLatency:
            return "dolphin-prod-229920351162.europe-west1.run.app"
        default:
            return "api.moveo.one"
        }
    }
    
    var queryParameters: [URLQueryItem]? {
        switch self {
        case .remoteConfig:
            return [
                URLQueryItem(name: "platform", value: "swift"),
                URLQueryItem(name: "lib_version", value: Constants.libVersion)
            ]
        default:
            return nil
        }
    }
    
    var urlParameter: String? {
        switch(self) {
        default:
            return nil
        }
    }
    
    var files: [[String: Any]]? {
        switch(self) {
        default:
            return nil
        }
    }
    
    var link: String? {
        switch(self) {
        default:
            return nil
        }
    }
    
    var isDev: Bool {
        return environment == .development
    }
}
