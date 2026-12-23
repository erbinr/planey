import CoreLocation
import Foundation
import MapKit
import PlaneyCore
import UserNotifications

/// Calcula a qué hora salir hacia el aeropuerto desde la ubicación actual, cada vez que se abre la app.
@MainActor
@Observable
final class LeavePlanner {
    static let shared = LeavePlanner()
    enum State { case idle, locating, denied, tooFar, failed, ready(LeavePlan) }
    private(set) var states: [UUID: State] = [:]
    private let manager = CLLocationManager()

    func update(_ flight: Flight, profile: UserProfile) async {
        guard let departure = flight.scheduledDeparture, let airport = flight.origin, let destination = flight.destination,
              departure > .now, departure.timeIntervalSinceNow < 24 * 3600, !flight.isCancelled else { states[flight.id] = nil; return }
        if case .locating = states[flight.id] { return }
        if case .ready = states[flight.id] {} else { states[flight.id] = .locating }
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        guard let here = await currentLocation() else {
            states[flight.id] = [.denied, .restricted].contains(manager.authorizationStatus) ? .denied : .failed
            return
        }
        let target = CLLocation(latitude: airport.coordinate.latitude, longitude: airport.coordinate.longitude)
        // Lejos del aeropuerto de salida la ruta no tiene sentido (sigues en otro viaje, por ejemplo).
        guard here.distance(from: target) < 400_000 else { states[flight.id] = .tooFar; return }

        let crossing = Borders.crossed(from: airport.countryCode, to: destination.countryCode)
        let lead = Double((crossing ? profile.leadLong : profile.leadShort) + (profile.checkedBag ? 20 : 0)) * 60
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: here.coordinate))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: target.coordinate))
        switch Transport(rawValue: profile.transport) ?? .car {
        case .car: request.transportType = .automobile
        case .transit: request.transportType = .transit
        case .walk: request.transportType = .walking
        }
        // Con la hora de llegada, Mapas usa el tráfico previsto para entonces y no el de ahora.
        request.arrivalDate = max(departure.addingTimeInterval(-lead), .now.addingTimeInterval(600))
        do {
            let eta = try await MKDirections(request: request).calculateETA()
            let plan = LeaveTime.plan(scheduledDeparture: departure, travelTime: eta.expectedTravelTime, lead: lead)
            states[flight.id] = .ready(plan)
            await notify(flight, plan)
        } catch { states[flight.id] = .failed }
    }

    private func currentLocation() async -> CLLocation? {
        await withTaskGroup(of: CLLocation?.self) { group in
            group.addTask {
                do {
                    for try await u in CLLocationUpdate.liveUpdates() {
                        if u.authorizationDenied || u.authorizationDeniedGlobally || u.authorizationRestricted { return nil }
                        if let l = u.location, l.horizontalAccuracy < 1000 { return l }
                    }
                } catch {}
                return nil
            }
            group.addTask { try? await Task.sleep(for: .seconds(20)); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    private func notify(_ flight: Flight, _ plan: LeavePlan) async {
        let id = "leave.\(flight.id.uuidString)", center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [id])
        guard plan.leaveAt > .now, (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
        let c = UNMutableNotificationContent()
        c.title = "Hora de salir hacia \(flight.from)"
        c.body = "Tu \(flight.flightNumber.spaced) sale a las \((flight.scheduledDeparture ?? .now).clock(flight.fromZone)). Unos \(Int(plan.travelTime / 60)) min de trayecto."
        c.sound = .default
        c.interruptionLevel = .active
        let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: plan.leaveAt)
        try? await center.add(UNNotificationRequest(identifier: id, content: c, trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)))
    }
}
