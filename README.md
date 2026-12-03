# Moveo Analytics Swift Library

<img src="https://www.moveo.one/assets/og_white.png" alt="Moveo Analytics Logo" width="200" />

**Current version: 1.1.0**

A powerful analytics library for iOS applications that provides comprehensive user interaction tracking and behavioral analysis through the Moveo One platform.

## Table of Contents

1. [Introduction](#introduction)
2. [Quick Start Guide](#quick-start-guide)
   - [Prerequisites](#prerequisites)
   - [Installation](#installation)
   - [Library Initialization](#library-initialization)
   - [Setup](#setup)
   - [Metadata and Additional Metadata](#metadata-and-additional-metadata)
   - [Track Data](#track-data)
3. [Remote Config](#remote-config)
4. [Event Types and Actions](#event-types-and-actions)
5. [Comprehensive Example Usage](#comprehensive-example-usage)
6. [Obtain API Key](#obtain-api-key)
7. [Dashboard Access](#dashboard-access)
8. [Prediction API](#prediction-api)
9. [Support](#support)
10. [Contributing](#contributing)

## Introduction

Moveo Analytics Swift Library is designed to capture and analyze user interactions within your iOS application. It provides detailed insights into user behavior, interaction patterns, and application usage through a comprehensive tracking system.

The library supports:
- **Context-based tracking** for organizing user sessions
- **Semantic grouping** for logical element organization
- **Flexible metadata** for enhanced analytics
- **Data processing** with configurable flush intervals
- **Multiple event types and actions** for comprehensive interaction capture

## Quick Start Guide

### Prerequisites

- Swift 5.7 or later
- Moveo One API key (obtain from [Moveo One App](https://app.moveo.one/))

### Installation

Add the Moveo Analytics Swift Library to your project using Swift Package Manager:

1. In Xcode, go to **File** → **Add Package Dependencies**
2. Enter the package URL: `https://github.com/your-repo/moveo-analytics-swift`
3. Select the latest version and add to your target

### Library Initialization

Initialize the library in your `AppDelegate` or `@main` app struct:

```swift
import MoveoOneLibrary

// Initialize with your API token
MoveoOne.instance.initialize(token: "YOUR_API_KEY")
```

### Setup

Configure additional parameters as needed. Every setter is optional; a setting you leave alone uses its default.

```swift
// Flush interval, in whole seconds: how long buffered events wait before they are sent.
// A value set in Remote Config overrides this one.
MoveoOne.instance.setFlushInterval(interval: 20)

// Logging to the device console, for debugging.
// A value set in Remote Config overrides this one.
MoveoOne.instance.setLogging(enabled: true)

// Latency tracking for predictions.
// A value set in Remote Config overrides this one.
MoveoOne.instance.calculateLatency(enabled: true)

// Predict timeout, in milliseconds.
// A value set in Remote Config overrides this one.
MoveoOne.instance.setPredictTimeout(timeoutMs: 800)

// Max buffer size, in events: the number of buffered events at which a flush is forced.
// A value set in Remote Config overrides this one.
MoveoOne.instance.setMaxBufferSize(size: 200)
```

| Setter | Unit | Default | Allowed range |
|--------|------|---------|---------------|
| `setFlushInterval(interval:)` | whole seconds | 10 | not limited |
| `setLogging(enabled:)` | `true` / `false` | `false` | |
| `calculateLatency(enabled:)` | `true` / `false` | `true` | |
| `setPredictTimeout(timeoutMs:)` | milliseconds | 500 | 100 to 5000 |
| `setMaxBufferSize(size:)` | events | 500 | 10 to 5000 |

`setPredictTimeout(timeoutMs:)` and `setMaxBufferSize(size:)` are new in version 1.1.0. A value outside the allowed range is not rejected: it is clamped to the nearest limit, and the library logs that it did so when logging is enabled. For example, `setPredictTimeout(timeoutMs: 50)` applies 100 ms.

A new predict timeout applies from the next `predict` call, a new max buffer size from the next tracked event, and a new flush interval from the next time the flush timer is scheduled.

Each of these five settings can also be set in [Remote Config](#remote-config), and a value set there overrides the one set in code.

### Metadata and Additional Metadata

The library supports two types of metadata management:

#### updateSessionMetadata()

Updates current session metadata. Session metadata should split sessions by information that influences content or creates visually different variations of the same application.

```swift
MoveoOne.instance.updateSessionMetadata([
    "test": "a",
    "locale": "eng",
    "app_version": "2.1.0"
])
```

#### updateAdditionalMetadata()

Updates additional metadata for the session. This is used as data enrichment and enables specific queries or analysis by the defined split.

```swift
MoveoOne.instance.updateAdditionalMetadata([
    "user_country": "US",
    "company": "example_company",
    "user_role": "admin", // or "user", "manager", "viewer"
    "acquisition_channel": "organic", // or "paid", "referral", "direct"
    "device_category": "mobile", // or "desktop", "tablet"
    "subscription_plan": "pro", // or "basic", "enterprise"
    "has_purchased": "true" // or "false"
])
```

**Metadata Support in Track and Tick Events:**

```swift
// Track with metadata
MoveoOne.instance.track(
    context: "checkout_screen",
    moveoOneData: MoveoOneData(
        semanticGroup: "user_interactions",
        id: "checkout_button",
        type: .button,
        action: .click,
        value: "proceed_to_payment",
        metadata: [
            "test": "a",
            "locale": "eng",
            "app_version": "2.1.0"
        ]
    )
)

// Tick with metadata
MoveoOne.instance.tick(
    moveoOneData: MoveoOneData(
        semanticGroup: "content_interactions",
        id: "product_card",
        type: .card,
        action: .appear,
        value: "product_view",
        metadata: [
            "test": "a",
            "locale": "eng",
            "app_version": "2.1.0"
        ]
    )
)
```

### Track Data

#### Understanding start() Calls and Context

**Single Session, Single Start**

You **do not need multiple start() calls for multiple contexts**. The `start()` method is called only **once at the beginning of a session** and must be called before any `track()` or `tick()` calls.

```swift
// Start session with context
MoveoOne.instance.start(
    context: "main_app_flow",
    metadata: [
        "test": "a",
        "locale": "eng",
        "app_version": "2.1.0"
    ]
)
```

#### When to Use Each Tracking Method

**Use track() when:**
- You want to explicitly specify the event context
- You need to change context between events
- You want to use different context than one specified in start method

```swift
MoveoOne.instance.track(
    context: "checkout_process",
    moveoOneData: MoveoOneData(
        semanticGroup: "user_interactions",
        id: "payment_button",
        type: .button,
        action: .click,
        value: "pay_now"
    )
)
```

**Use tick() when:**
- You're tracking events within the same context
- You want tracking without explicitly defining context
- You want to track events in same context specified in start method

```swift
MoveoOne.instance.tick(
    moveoOneData: MoveoOneData(
        semanticGroup: "screen_0",
        id: "text_view_1",
        type: .text,
        action: .view,
        value: "welcome_message"
    )
)
```

#### Context Definition

- **Context** represents large, independent parts of the application and serves to divide the app into functional units that can exist independently of each other
- Examples: `onboarding`, `main_app_flow`, `checkout_process`

#### Semantic Groups

- **Semantic groups** are logical units **within a context** that group related elements
- Depending on the application, this could be a group of elements or an entire screen (most common)
- Examples: `navigation`, `user_input`, `content_interaction`

## Remote Config

Remote Config lets you change how the library behaves in apps that are already installed, without an app release. It is a set of values held in Moveo One for your organization. There is one Remote Config per organization, so it applies to every app that uses that organization's API token and to no other.

### Where to set it

Remote Config is set in the [Moveo One App](https://app.moveo.one/), in the settings of your organization. Changing it requires the admin role on the organization; other members can see the current values. No change to your app's code is needed: the library picks up whatever is set there.

### What it controls

Remote Config can set the same five settings you can set in code:

| Setting | Setter in code | Remote Config range |
|---------|----------------|---------------------|
| Predict timeout | `setPredictTimeout(timeoutMs:)` | 100 to 5000 ms |
| Max buffer size | `setMaxBufferSize(size:)` | 10 to 5000 events |
| Flush interval | `setFlushInterval(interval:)` | 1 to 300 seconds |
| Logging | `setLogging(enabled:)` | on / off |
| Latency tracking | `calculateLatency(enabled:)` | on / off |

Each setting is independent: your organization can set one remotely and leave the others unset. Nothing else is remotely configurable.

### Precedence

For each setting, the library uses the first of these that is set:

1. the value in **Remote Config**,
2. the value **set in code** with the setter,
3. the **default**.

A remote value overrides the setter in both directions. Logging enabled in code can be switched off remotely, and latency tracking disabled in code can be switched on remotely. If your organization sets nothing in Remote Config, the library behaves exactly as your code and the defaults say.

Remotely enabled logging prints to the device console exactly as `setLogging(enabled: true)` does, which includes the full outgoing requests with your API token. It is intended for short diagnostic periods and should be switched off again afterwards.

### When it is fetched

- The library fetches Remote Config when you call `initialize` with a non-empty token, and at no other time. There is no periodic refresh and no refresh when the app returns to the foreground.
- The fetch runs in the background. `initialize` returns immediately, and tracking, flushing and `predict` never wait for it.
- Once the fetch has succeeded, calling `initialize` again with the same token makes no further request during that launch. Calling it with a different token discards the values fetched for the previous one and fetches for the new one.
- If the fetch fails, the app carries on with the values set in code or the defaults. A failure that may be momentary (no connection, a timeout, a server error) is retried once, 5 seconds later.
- A fetched value is used from the moment it arrives: the predict timeout by the next `predict` call, the max buffer size by the next tracked event, the flush interval from the next time the flush timer is scheduled, and logging and latency tracking immediately.

A change made to Remote Config therefore reaches each device the next time the app is launched on it.

### Nothing is stored on the device

Remote Config is held in memory only. The library writes nothing to your app's storage for it. Each launch therefore uses the values set in code or the defaults until the fetch returns, and for the whole launch when the device is offline.

### Turning Remote Config off

Remote Config is on by default. To turn it off, pass `remoteConfigEnabled: false` when you initialize the library:

```swift
MoveoOne.instance.initialize(token: "YOUR_API_KEY", remoteConfigEnabled: false)
```

When it is off, the library makes no Remote Config request at all, and only the values set in code and the defaults apply. `initialize(token:)` without the second parameter leaves Remote Config on.

## Event Types and Actions

### Available Event Types

| Type | Description |
|------|-------------|
| `button` | Interactive buttons |
| `text` | Text elements |
| `textEdit` | Text input fields |
| `image` | Single images |
| `images` | Multiple images |
| `image_scroll_horizontal` | Horizontal image scrolling |
| `image_scroll_vertical` | Vertical image scrolling |
| `picker` | Selection pickers |
| `slider` | Slider controls |
| `switchControl` | Toggle switches |
| `progressBar` | Progress indicators |
| `checkbox` | Checkbox controls |
| `radioButton` | Radio button controls |
| `table` | Table views |
| `collection` | Collection views |
| `segmentedControl` | Segmented controls |
| `stepper` | Stepper controls |
| `datePicker` | Date pickers |
| `timePicker` | Time pickers |
| `searchBar` | Search bars |
| `webView` | Web view components |
| `scrollView` | Scroll views |
| `activityIndicator` | Loading indicators |
| `video` | Video elements |
| `videoPlayer` | Video players |
| `audioPlayer` | Audio players |
| `map` | Map components |
| `tabBar` | Tab bar components |
| `tabBarPage` | Tab bar pages |
| `tabBarPageTitle` | Tab bar page titles |
| `tabBarPageSubtitle` | Tab bar page subtitles |
| `toolbar` | Toolbar components |
| `alert` | Alert dialogs |
| `alertTitle` | Alert titles |
| `alertSubtitle` | Alert subtitles |
| `modal` | Modal dialogs |
| `toast` | Toast notifications |
| `badge` | Badge elements |
| `dropdown` | Dropdown menus |
| `card` | Card components |
| `chip` | Chip elements |
| `grid` | Grid layouts |
| `custom` | Custom elements |

### Available Event Actions

| Action | Description |
|--------|-------------|
| `click` | Element clicked (normalized to `tap`) |
| `view` | Element viewed (normalized to `appear`) |
| `appear` | Element appeared |
| `disappear` | Element disappeared |
| `swipe` | Swipe gesture |
| `scroll` | Scroll action |
| `drag` | Drag action |
| `drop` | Drop action |
| `tap` | Tap gesture |
| `doubleTap` | Double tap gesture |
| `longPress` | Long press gesture |
| `pinch` | Pinch gesture |
| `zoom` | Zoom action |
| `rotate` | Rotate action |
| `submit` | Form submission |
| `select` | Selection action |
| `deselect` | Deselection action |
| `hover` | Hover action |
| `focus` | Focus action |
| `blur` | Blur action |
| `input` | Input action |
| `valueChange` | Value change |
| `dragStart` | Drag start |
| `dragEnd` | Drag end |
| `load` | Load action (normalized to `appear`) |
| `unload` | Unload action (normalized to `disappear`) |
| `refresh` | Refresh action |
| `play` | Play action |
| `pause` | Pause action |
| `stop` | Stop action |
| `seek` | Seek action |
| `error` | Error action |
| `success` | Success action |
| `cancel` | Cancel action |
| `retry` | Retry action |
| `share` | Share action |
| `open` | Open action (normalized to `appear`) |
| `close` | Close action (normalized to `disappear`) |
| `expand` | Expand action |
| `collapse` | Collapse action |
| `edit` | Edit action |
| `custom` | Custom action |

## Comprehensive Example Usage

Here's a complete example showing how to integrate Moveo Analytics in a SwiftUI app:

```swift
import MoveoOneLibrary
import SwiftUI

struct MainContentView: View {
    @State private var inputText: String = ""
    
    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack {
                    Text("Moveo One")
                        .font(.system(size: 32, weight: .bold))
                        .foregroundColor(Color(red: 0.1, green: 0.2, blue: 0.36))
                        .padding(.top, 60)
                        .padding(.bottom, 40)
                                                    .onAppear {
                                // Track screen appearance
                                MoveoOne.instance.tick(
                                    moveoOneData: MoveoOneData(
                                        semanticGroup: "content_interactions",
                                        id: "main_title",
                                        type: .text,
                                        action: .appear,
                                        value: "app_title"
                                    )
                                )
                            }
                    
                    // Content Container
                    VStack {
                        Text("This is an example SwiftUI app made for demo purposes.")
                            .font(.system(size: 16))
                            .foregroundColor(Color(red: 0.29, green: 0.33, blue: 0.41))
                            .lineSpacing(6)
                            .multilineTextAlignment(.center)
                            .padding(.bottom, 30)
                            .onAppear {
                                trackParagraphImpression()
                            }
                        
                        // Buttons
                        VStack(spacing: 16) {
                            Button("Button One") {
                                handleButtonPress("Button One")
                            }
                            .onAppear {
                                MoveoOne.instance.tick(
                                    moveoOneData: MoveoOneData(
                                        semanticGroup: "content_interactions",
                                        id: "main_button",
                                        type: .button,
                                        action: .appear,
                                        value: "Button One"
                                    )
                                )
                            }
                            .onDisappear {
                                MoveoOne.instance.tick(
                                    moveoOneData: MoveoOneData(
                                        semanticGroup: "content_interactions",
                                        id: "main_button",
                                        type: .button,
                                        action: .disappear,
                                        value: "Button One",
                                        metadata: [:]
                                    )
                                )
                            }
                            .buttonStyle(MoveoButtonStyle(primary: true))
                            
                            Button("Button Two") {
                                handleButtonPress("Button Two")
                            }
                            .buttonStyle(MoveoButtonStyle(primary: false))
                        }
                        .padding(.bottom, 20)
                        
                        // Text Field
                        TextField("Type something...", text: $inputText)
                            .textFieldStyle(MoveoTextFieldStyle())
                            .onSubmit(handleInputSubmit)
                    }
                    .padding(25)
                    .background(Color.white)
                    .cornerRadius(20)
                    .shadow(color: Color(red: 0.17, green: 0.42, blue: 0.69).opacity(0.1), radius: 10, y: 4)
                    .frame(width: geometry.size.width * 0.85)
                }
            }
            .background(Color(red: 0.94, green: 0.97, blue: 0.98))
        }
    }
    
    private func trackParagraphImpression() {
        MoveoOne.instance.tick(
            moveoOneData: MoveoOneData(
                semanticGroup: "content_interactions",
                id: "intro_paragraph",
                type: .text,
                action: .view,
                value: "demo_description",
                
            )
        )
    }
    
    private func handleButtonPress(_ buttonName: String) {
        MoveoOne.instance.track(
            context: "main_screen",
            moveoOneData: MoveoOneData(
                semanticGroup: "user_interactions",
                id: "main_button",
                type: .button,
                action: .click,
                value: "primary_action",
       
            )
        )
    }
    
    private func handleInputSubmit() {
        MoveoOne.instance.track(
            context: "main_screen",
            moveoOneData: MoveoOneData(
                semanticGroup: "user_interactions",
                id: "main_input",
                type: .textEdit,
                action: .input,
                value: "text_entered",
  
            )
        )
    }
}

@main
struct SimpleExampleAppApp: App {
    init() {
        // Initialize Moveo Analytics
        MoveoOne.instance.initialize(token: "YOUR_API_KEY")
        // Values set here apply unless Remote Config sets the same setting
        MoveoOne.instance.setLogging(enabled: true)
        MoveoOne.instance.setFlushInterval(interval: 5) // seconds
        
        // Start session with context
        MoveoOne.instance.start(
            context: "main_screen",
            metadata: [
                "test": "a",
                "locale": "eng",
                "app_version": "2.1.0"
            ]
        )
        
        // Update additional metadata
        MoveoOne.instance.updateAdditionalMetadata([
            "user_country": "US",
            "company": "example_company",
            "user_role": "admin"
        ])
    }
    
    var body: some Scene {
        WindowGroup {
            MainContentView()
        }
    }
}
```

## Obtain API Key

You can find your organization's API token in the [Moveo One App](https://app.moveo.one/). Navigate to your organization settings to retrieve your unique API key.

## Dashboard Access

Once your data is being tracked, you can access your analytics through [Moveo One Dashboard](https://app.moveo.one/). The dashboard provides comprehensive insights into user behavior, interaction patterns, and application performance.

## Prediction API

The MoveoOne library includes a prediction method that allows you to get real-time predictions from your trained models.

### Basic Usage

```swift
// Initialize and start MoveoOne first
MoveoOne.instance.initialize(token: "YOUR_TOKEN_HERE")
MoveoOne.instance.start(context: "YOUR_CONTEXT", metadata: nil)

// Get prediction from a model
await MoveoOne.instance.predict(modelId: "your-model-id")
```

### Using Swift's Result Type

The predict method returns a `Result<MoveoOnePredictionResponse, MoveoOneRequestError>`:

```swift
let result = await MoveoOne.instance.predict(modelId: "your-model-id")

switch result {
case .success(let response):
    if response.success {
        print("Prediction probability: \(response.prediction_probability ?? 0.0)")
        print("Binary result: \(response.prediction_binary ?? false)")
    } else {
        print("Error: \(response.message ?? "Unknown error")")
        print("Status: \(response.status)")
    }
case .failure(let error):
    print("Network error: \(error)")
}
```

### Using Async/Await with Do-Catch

```swift
do {
    let result = await MoveoOne.instance.predict(modelId: "your-model-id")
    switch result {
    case .success(let response):
        if response.success {
            handlePrediction(response.prediction_probability)
        } else {
            handleError(response)
        }
    case .failure(let error):
        handleNetworkError(error)
    }
} catch {
    // Handle unexpected errors
    print("Unexpected error: \(error)")
}
```

### Response Examples

### Success Response

```swift
MoveoOnePredictionResponse(
    success: true,
    status: "success",
    prediction_probability: 0.85,
    prediction_binary: true,
    message: nil
)
```

### Error Responses

#### Not Initialized
```swift
MoveoOnePredictionResponse(
    success: false,
    status: "not_initialized",
    message: "MoveoOne must be started before using predict method. Call start() first."
)
```

#### Invalid Model ID
```swift
MoveoOnePredictionResponse(
    success: false,
    status: "invalid_model_id",
    message: "Model ID is required and must be a non-empty string"
)
```

#### Model Loading/Validating (Pending State)
```swift
MoveoOnePredictionResponse(
    success: false,
    status: "pending",
    message: "Model is loading, please try again"
)
```

#### Model Not Found
```swift
MoveoOnePredictionResponse(
    success: false,
    status: "not_found",
    message: "Model not found or not accessible"
)
```

#### Conflict Error
```swift
MoveoOnePredictionResponse(
    success: false,
    status: "conflict",
    message: "Conditional event not found"
)
```

#### Target Already Reached Error
```swift
MoveoOnePredictionResponse(
    success: false,
    status: "target_already_reached",
    message: "Completion target already reached - prediction not applicable"
)
```

#### Server Error
```swift
MoveoOnePredictionResponse(
    success: false,
    status: "server_error",
    message: "Server error processing prediction request"
)
```

#### Network Error
```swift
MoveoOnePredictionResponse(
    success: false,
    status: "network_error",
    message: "Network error - please check your connection"
)
```

#### Timeout
```swift
MoveoOnePredictionResponse(
    success: false,
    status: "timeout",
    message: "Request timed out after 500 milliseconds"
)
```

The message states the predict timeout that applied to that call, so it shows a different number when the timeout has been set in code or in Remote Config.

### Predict Timeout

The predict timeout is configurable and defaults to **500 milliseconds**. In versions before 1.1.0 it was fixed at 400 milliseconds, so an app that sets nothing waits up to 100 ms longer after upgrading.

```swift
// In milliseconds. Allowed range 100 to 5000; a value outside it is clamped to the nearest limit.
// A value set in Remote Config overrides this one.
MoveoOne.instance.setPredictTimeout(timeoutMs: 800)
```

The timeout is measured as in earlier versions: it is the longest the library waits for data from the server, not a limit on the total time of the `predict` call. The wait restarts each time part of the response arrives, so a response that arrives in several pieces can take longer than the timeout.

### Latency Tracking

The library automatically tracks prediction request latency when enabled (enabled by default). This feature measures the total execution time from when a prediction request is sent until the response is received, and sends this data to the Dolphin service for monitoring and analytics.

#### Enable/Disable Latency Tracking

```swift
// Enable latency tracking (default behavior)
MoveoOne.instance.calculateLatency(enabled: true)

// Disable latency tracking
MoveoOne.instance.calculateLatency(enabled: false)
```

A value set in [Remote Config](#remote-config) overrides this setter: latency tracking disabled here can be switched on remotely, and the other way round.

#### How It Works

- Latency tracking is **asynchronous** and **non-blocking** - it doesn't affect prediction response time
- Timing is measured using high-precision timestamps (`CFAbsoluteTimeGetCurrent()`)
- Latency data is sent to moveo endpoint after the prediction response is returned
- Works for both successful predictions and timeout scenarios

### Important Notes

- The `predict` method is **async** and **non-blocking** - it won't affect your app's UI performance
- Every prediction request has a timeout to prevent hanging: 500 milliseconds by default (400 milliseconds in versions before 1.1.0), configurable with `setPredictTimeout(timeoutMs:)` or in Remote Config. See [Predict Timeout](#predict-timeout)
- The method automatically uses the current session ID and sends all buffered events to the prediction service
- Always check `success: true` for complete predictions 
- Make sure to start MoveoOne with `start()` before calling `predict()`

## Support

For any issues or support, feel free to:

- Open an **issue** on our [GitHub repository](https://github.com/divstechnologydev/moveoone-flutter/issues)
- Email us at [**info@moveo.one**](mailto:info@moveo.one)

## Contributing

### Running the Tests

The library targets iOS only, so its tests run on an iOS simulator rather than with `swift test`. From the repository root:

```bash
xcodebuild test \
  -scheme MoveoOneLibrary \
  -destination 'platform=iOS Simulator,name=iPhone 16'
```

Use the name of any simulator you have installed (`xcrun simctl list devices available` lists them). To run a single test, add `-only-testing:MoveoOneLibraryTests/MoveoOneTests/<testName>`.

One test calls `initialize` from several threads at once. A data race only fails it under Thread Sanitizer, so when changing how the SDK holds its state, also run:

```bash
TEST_RUNNER_TSAN_OPTIONS="halt_on_error=1" xcodebuild test \
  -scheme MoveoOneLibrary \
  -destination 'platform=iOS Simulator,name=iPhone 16' \
  -enableThreadSanitizer YES \
  -only-testing:MoveoOneLibraryTests/RemoteConfigTests/testConcurrentInitializeCallsWithDifferentTokensLeaveOneTokenInUseForRequestsAndRemoteConfigAlike
```

The tests never touch the network. They construct the SDK with a stubbed network session (`Tests/MoveoOneLibraryTests/StubNetwork.swift`) that records every outgoing request and plays back configured responses, then drive the SDK's public methods and assert on those requests and on the returned results.

---

**Note:** This library is designed for iOS applications and requires iOS 15.0 or later. Make sure to handle user privacy and data collection in compliance with relevant regulations.
