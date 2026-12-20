// [device-access] After consent, share a typed city or a single foreground Core Location fix.

import CoreLocation
import Foundation
import MapKit
import UIKit

enum LocationAccess: DeviceAccessHandler {
    static let kind = DeviceAccess.Kind.location

    static var permission: DeviceAccessPermission {
        switch LocationCenter.shared.status {
        case .authorizedAlways, .authorizedWhenInUse: .allowed
        case .notDetermined: .notAsked
        default: .denied // .denied, .restricted
        }
    }

    static var permissionNote: String? {
        let center = LocationCenter.shared
        guard permission == .allowed, center.approximate else { return nil }
        return "Precise Location is off for \(AppIdentity.current.displayName) in \(DeviceWord.settingsApp), so Street Address and Exact Location are only approximate."
    }

    // A settings switch alone must never trigger the system prompt.
    static func requestPermission(turningOn key: String) async -> Bool {
        foreground && ["city", "address", "exact"].contains(key) && permission == .allowed
    }

    private static var foreground: Bool {
        !Task.isCancelled && DeviceAccessCenter.appOpen && UIApplication.shared.applicationState == .active
    }

    static func precision(_ asked: String?, scopes: Set<String>) -> String? {
        let level = asked == "exact" || asked == "address" ? asked : "city"
        return DeviceAccess.locationPrecision(asked: level, scopes: scopes)
    }

    static func accuracy(for precision: String) -> CLLocationAccuracy {
        switch precision {
        case "exact": kCLLocationAccuracyBest
        case "address": kCLLocationAccuracyNearestTenMeters
        default: kCLLocationAccuracyReduced
        }
    }

    static func answer(_ request: DeviceAccess.Request, scopes: Set<String>) async -> DeviceAccess.Answer {
        guard let precision = Self.precision(request.string("precision", max: 10), scopes: scopes) else {
            return .unavailable(DeviceAccess.offWords(.location))
        }
        let closed = DeviceAccess.Answer.unavailable("Location needs \(DeviceAccess.app) open on the \(DeviceWord.name).")
        guard foreground else { return closed }
        let saved = savedCity()
        if permission != .allowed || (precision == "city" && saved != nil) {
            let choice = await chooseSource(saved: saved, canLocate: permission != .denied)
            guard foreground else { return closed }
            switch choice {
            case .manual(let text):
                return manualCity(text) ?? .unavailable("No city was entered.")
            case .forget:
                forgetCity()
                return .unavailable("The saved city was removed. No location was shared.")
            case .cancel: return .unavailable("No location was shared.")
            case .device: break
            }
        }
        let center = LocationCenter.shared
        if center.status == .notDetermined {
            _ = await center.requestWhenInUse()
            // System permission UI can leave the app inactive briefly after the delegate callback.
            for _ in 0..<20 where UIApplication.shared.applicationState == .inactive && !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
        guard foreground else { return closed }
        guard permission == .allowed else { return .unavailable(DeviceAccess.notAllowedWords(.location)) }
        let fix = await center.fix(accuracy: accuracy(for: precision), timeout: 15)
        guard foreground, permission == .allowed else { return closed }
        switch fix {
        case .failed(let message): return .failed(message)
        case .found(let location):
            let answer = await result(for: location, precision: precision, approximate: center.approximate)
            guard foreground, permission == .allowed else { return closed }
            return answer
        }
    }

    private static let cityKey = "deviceAccess.manualCity"

    static func savedCity(in defaults: UserDefaults = .standard) -> String? {
        defaults.string(forKey: cityKey)
    }

    static func forgetCity(in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: cityKey)
    }

    static func manualCity(_ text: String, defaults: UserDefaults = .standard) -> DeviceAccess.Answer? {
        let city = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !city.isEmpty, city.count <= 100, city.rangeOfCharacter(from: .newlines) == nil else { return nil }
        defaults.set(city, forKey: cityKey)
        return .done(["precision": "city", "source": "manual", "place": .object(["city": .string(city)])])
    }

    private enum Source: Sendable { case manual(String), device, forget, cancel }

    private static func chooseSource(saved: String?, canLocate: Bool) async -> Source {
        // The preceding consent alert may still be dismissing.
        for _ in 0..<20 {
            guard foreground else { return .cancel }
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive && $0.keyWindow != nil }
            if let host = FailureAlert.topmost(scene?.keyWindow?.rootViewController),
               !(host is UIAlertController), host.presentedViewController == nil, host.viewIfLoaded?.window != nil {
                return await presentChoice(on: host, saved: saved, canLocate: canLocate)
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return .cancel
    }

    private static func presentChoice(on host: UIViewController, saved: String?, canLocate: Bool) async -> Source {
        let alert = UIAlertController(title: String(localized: "Share a City"), message: String(localized: "Enter a city for weather or other local requests. Save & Share stores it on this device and shares only the city, without using Location Services."), preferredStyle: .alert)
        alert.addTextField { field in
            field.placeholder = String(localized: "City")
            field.text = saved
            field.clearButtonMode = .whileEditing
            field.autocapitalizationType = .words
        }
        let (choices, continuation) = AsyncStream<Source>.makeStream(bufferingPolicy: .bufferingOldest(1))
        defer {
            continuation.finish()
            if alert.presentingViewController != nil && !alert.isBeingDismissed { alert.dismiss(animated: false) }
        }
        alert.addAction(UIAlertAction(title: String(localized: "Save & Share"), style: .default) { [weak alert] _ in
            continuation.yield(.manual(alert?.textFields?.first?.text ?? ""))
        })
        if canLocate {
            alert.addAction(UIAlertAction(title: String(localized: "Use Current Location"), style: .default) { _ in continuation.yield(.device) })
        }
        if saved != nil {
            alert.addAction(UIAlertAction(title: String(localized: "Forget Saved City"), style: .destructive) { _ in continuation.yield(.forget) })
        }
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel) { _ in continuation.yield(.cancel) })
        host.present(alert, animated: true)
        let monitor = Task { @MainActor in
            while foreground && alert.presentingViewController != nil {
                try? await Task.sleep(for: .milliseconds(200))
            }
            continuation.finish()
        }
        defer { monitor.cancel() }
        var iterator = choices.makeAsyncIterator()
        return await iterator.next() ?? .cancel
    }

    private static func result(for location: CLLocation, precision: String, approximate: Bool) async -> DeviceAccess.Answer {
        let found = await Self.reverseGeocode(location)
        var place: [String: JSONValue] = [:]
        if let city = found.city { place["city"] = .string(city) }
        if let region = found.region { place["region"] = .string(region) }
        if let country = found.country { place["country"] = .string(country) }
        if precision != "city", let address = found.address { place["address"] = .string(address) }

        var result: [String: JSONValue] = [
            "precision": .string(precision),
            "place": .object(place),
            "at": .string(DeviceAccess.stamp(location.timestamp)),
            "timezone": .string(TimeZone.current.identifier),
        ]
        if precision == "exact" {
            result["coordinates"] = .object([
                "latitude": .number(location.coordinate.latitude),
                "longitude": .number(location.coordinate.longitude),
                "accuracy_m": .number(location.horizontalAccuracy),
            ])
        }
        return .done(DeviceAccess.locationApproximated(result, approximate: approximate, accuracy: location.horizontalAccuracy))
    }

    /// MapKit's reverse geocoder (iOS 26). It doesn't break a state or province out on its own, so
    /// `DeviceAccess.locationRegion` reads it from the "Cupertino, CA" string. Nothing found, or MapKit couldn't:
    /// every part comes back nil (the answer just carries less).
    private static func reverseGeocode(_ location: CLLocation) async -> (city: String?, region: String?, country: String?, address: String?) {
        guard let geocode = MKReverseGeocodingRequest(location: location) else { return (nil, nil, nil, nil) }
        guard let items = try? await geocode.mapItems, let parts = items.first?.addressRepresentations else {
            return (nil, nil, nil, nil)
        }
        let city = parts.cityName
        let region = DeviceAccess.locationRegion(city: city, cityWithContext: parts.cityWithContext)
        let country = parts.regionName
        let address = parts.fullAddress(includingRegion: false, singleLine: true)
        return (city, region, country, address)
    }
}

/// CoreLocation's delegate callbacks aren't actor-isolated, so this hops to the main actor itself; it's created
/// there (lazily, on first use) and every call into it happens there too.
@MainActor private final class LocationCenter: NSObject, CLLocationManagerDelegate {
    static let shared = LocationCenter()

    private let manager = CLLocationManager()
    private var authPending: Pending<CLAuthorizationStatus>?
    private var locationPending: Pending<LocationFix>?

    override init() {
        super.init()
        manager.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(stopFix), name: UIApplication.didEnterBackgroundNotification, object: nil)
    }

    @objc private func stopFix() {
        guard let pending = locationPending else { return }
        manager.stopUpdatingLocation()
        locationPending = nil
        pending.finish(.failed("Location requires the app to stay open."))
    }

    var status: CLAuthorizationStatus { manager.authorizationStatus }
    /// iOS's Precise Location is off for the app: every fix is a rough one.
    var approximate: Bool { manager.accuracyAuthorization == .reducedAccuracy }

    func requestWhenInUse() async -> CLAuthorizationStatus {
        guard status == .notDetermined else { return status }
        return await waitForAuthorizationChange { self.manager.requestWhenInUseAuthorization() }
    }

    private func waitForAuthorizationChange(timeout: Double = 30, _ ask: @MainActor () -> Void) async -> CLAuthorizationStatus {
        await withCheckedContinuation { continuation in
            let pending = Pending(continuation)
            if let previous = authPending {
                previous.finish(self.manager.authorizationStatus)
            }
            authPending = pending
            ask()
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(timeout))
                guard !pending.done else { return }
                pending.finish(self.manager.authorizationStatus)
                if self.authPending === pending { self.authPending = nil }
            }
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        // Not `manager.authorizationStatus`: that parameter isn't Sendable, and `self.manager` is the same instance.
        Task { @MainActor in
            let status = self.manager.authorizationStatus
            guard status != .notDetermined else { return }
            self.authPending?.finish(status)
            self.authPending = nil
        }
    }

    /// One fix, or why not, within `timeout` seconds (cancelled and its late answer dropped past it).
    func fix(accuracy: CLLocationAccuracy, timeout: Double) async -> LocationFix {
        return await withCheckedContinuation { continuation in
            let pending = Pending(continuation)
            if let previous = locationPending {
                previous.finish(.failed("A newer location request replaced this one."))
            }
            locationPending = pending
            manager.desiredAccuracy = accuracy
            manager.requestLocation()
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(timeout))
                guard !pending.done else { return }
                pending.finish(.failed("The \(DeviceWord.name) took too long to get your location."))
                if self.locationPending === pending {
                    self.manager.stopUpdatingLocation()
                    self.locationPending = nil
                }
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in
            guard let location = locations.last else { return }
            self.locationPending?.finish(.found(location))
            self.locationPending = nil
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            self.locationPending?.finish(.failed("The \(DeviceWord.name) couldn’t get your location."))
            self.locationPending = nil
        }
    }
}

/// A one-shot fix. Not `Result<CLLocation, String>`: `Result`'s failure side has to be an `Error`, and a
/// plain message is plainer to read at the call site. `@unchecked`: CLLocation isn't marked Sendable, but it's an
/// immutable snapshot of a fix, safe to read from anywhere.
private enum LocationFix: @unchecked Sendable {
    case found(CLLocation)
    case failed(String)
}

/// One continuation, resumed at most once (a second resume would crash).
@MainActor private final class Pending<Value: Sendable> {
    private var continuation: CheckedContinuation<Value, Never>?
    nonisolated init(_ continuation: CheckedContinuation<Value, Never>) { self.continuation = continuation }
    var done: Bool { continuation == nil }
    func finish(_ value: Value) {
        continuation?.resume(returning: value)
        continuation = nil
    }
}
