import CoreLocation
import CoreMotion
import Foundation

/// GPS speed and phone motion. Running GPS with background updates is also
/// what lets iOS keep the app alive while the phone is locked.
@MainActor
final class RideSensors: NSObject, ObservableObject {
    @Published private(set) var problem: String?

    var onSpeed: ((Double?) -> Void)?
    var onMotion: ((Double) -> Void)?

    private let location = CLLocationManager()
    private let motion = CMMotionManager()
    private var wanted = false

    override init() {
        super.init()
        location.delegate = self
        location.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        location.distanceFilter = kCLDistanceFilterNone
        location.activityType = .otherNavigation
        location.pausesLocationUpdatesAutomatically = false
    }

    func start() {
        guard !wanted else { return }
        wanted = true
        problem = nil
        if location.authorizationStatus == .notDetermined {
            location.requestWhenInUseAuthorization()
        } else {
            startLocation()
        }
        guard motion.isDeviceMotionAvailable else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 50
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let a = data?.userAcceleration else { return }
            let magnitude = (a.x * a.x + a.y * a.y + a.z * a.z).squareRoot() * 9.81
            MainActor.assumeIsolated { self?.onMotion?(magnitude) }
        }
    }

    func stop() {
        wanted = false
        location.stopUpdatingLocation()
        motion.stopDeviceMotionUpdates()
    }

    private func startLocation() {
        switch location.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            problem = location.accuracyAuthorization == .reducedAccuracy
                ? "Turn on Precise Location for this app so the speed is right." : nil
            location.allowsBackgroundLocationUpdates = true
            location.showsBackgroundLocationIndicator = true
            location.startUpdatingLocation()
        case .denied, .restricted:
            problem = "Allow Location in iPhone Settings. Without it there is no speed, and the panel stops when the phone locks."
        default:
            break
        }
    }
}

extension RideSensors: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            if wanted { startLocation() }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last, last.timestamp.timeIntervalSinceNow > -5 else { return }
        // A negative speed means iOS does not know it. That is not the same as stopped.
        let mph = last.speed >= 0 ? last.speed * 2.23694 : nil
        MainActor.assumeIsolated { onSpeed?(mph) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // GPS keeps trying by itself. Lost permission arrives as an authorization change.
    }
}
