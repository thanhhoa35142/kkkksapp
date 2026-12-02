import MapKit
import Observation

/// Place search for the map (F3) — MKLocalSearchCompleter suggestions,
/// resolved to a coordinate with MKLocalSearch on tap.
@MainActor @Observable
final class LocalSearch {
    struct Result: Identifiable {
        let id = UUID()
        let title: String
        let subtitle: String
        fileprivate let completion: MKLocalSearchCompletion
    }

    var query = ""
    private(set) var results: [Result] = []

    /// Call when `query` changes (from the view's onChange).
    func update() {
        if query.isEmpty { results = [] }
        completer.queryFragment = query
    }

    /// Biases autocomplete results toward the visible map region.
    func setRegion(_ region: MKCoordinateRegion) {
        completer.region = region
    }

    /// Resolves a free-text query when the user presses Return without tapping
    /// a suggestion row.
    func resolveQuery(_ text: String) async -> CLLocationCoordinate2D? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let first = results.first, let coord = await resolve(first) {
            return coord
        }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = trimmed
        request.region = completer.region
        do {
            let response = try await MKLocalSearch(request: request).start()
            return response.mapItems.first?.placemark.coordinate
        } catch {
            Log.geo.error("local query search failed: \(ErrorSummary.describe(error), privacy: .public)")
            return nil
        }
    }

    private let completer = MKLocalSearchCompleter()
    private let delegate = Delegate()

    init() {
        completer.resultTypes = [.address, .pointOfInterest]
        completer.delegate = delegate
        delegate.onResults = { [weak self] completions in
            MainActor.assumeIsolated {
                self?.results = completions.prefix(8).map {
                    Result(title: $0.title, subtitle: $0.subtitle, completion: $0)
                }
            }
        }
    }

    func resolve(_ result: Result) async -> CLLocationCoordinate2D? {
        let request = MKLocalSearch.Request(completion: result.completion)
        do {
            let response = try await MKLocalSearch(request: request).start()
            return response.mapItems.first?.placemark.coordinate
        } catch {
            Log.geo.error("local search failed: \(ErrorSummary.describe(error), privacy: .public)")
            return nil
        }
    }

    private final class Delegate: NSObject, MKLocalSearchCompleterDelegate {
        var onResults: (([MKLocalSearchCompletion]) -> Void)?

        func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
            onResults?(completer.results)
        }

        func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
            onResults?([])
        }
    }
}
