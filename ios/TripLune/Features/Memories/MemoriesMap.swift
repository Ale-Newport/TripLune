import MapKit
import SwiftUI

/// Route map: stops in order, photo locations as thumbnails and a chronological path through photos and plans.
struct MemoryMapSection: View {
    let trip: Trip
    let openPhotos: ([MemoryPhoto], MemoryPhoto) -> Void
    @State private var expanded = false

    var body: some View {
        let located = trip.photos.filter { !$0.isHidden && $0.lat != nil && $0.lon != nil }
        let unplaced = trip.photos.filter { !$0.isHidden && $0.lat == nil }.count
        VStack(alignment: .leading, spacing: Lune.Space.m) {
            MemoryRouteMap(trip: trip, openPhotos: openPhotos)
                .frame(height: 440)
                .clipShape(.rect(cornerRadius: Lune.Radius.l, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    Button { expanded = true } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right").font(.headline).frame(width: 40, height: 40)
                    }
                    .buttonStyle(.glass)
                    .padding(10)
                    .accessibilityLabel(Text("Full-screen map"))
                }
            HStack(spacing: Lune.Space.l) {
                legend(color: Lune.tripColor(hue: trip.themeHue), text: "Route between stops")
                legend(color: Lune.coral, text: "Your day-to-day path", dashed: true)
            }
            .font(.caption)
            if unplaced > 0 {
                Label("\(unplaced) photo(s) have no location and aren't on the map.", systemImage: "location.slash")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if located.isEmpty && trip.liveStops.allSatisfy({ $0.lat == nil }) {
                Text("Add stops with places, or photos with location, to draw your route.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .fullScreenCover(isPresented: $expanded) {
            NavigationStack {
                MemoryRouteMap(trip: trip, openPhotos: { photos, p in expanded = false; openPhotos(photos, p) })
                    .ignoresSafeArea(edges: .bottom)
                    .navigationTitle("Route")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { expanded = false } } }
            }
        }
    }

    private func legend(color: Color, text: LocalizedStringKey, dashed: Bool = false) -> some View {
        HStack(spacing: 6) {
            Capsule().stroke(color, style: StrokeStyle(lineWidth: 3, dash: dashed ? [4, 3] : [])).frame(width: 22, height: 3)
            Text(text).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

struct MemoryRouteMap: View {
    let trip: Trip
    let openPhotos: ([MemoryPhoto], MemoryPhoto) -> Void
    @State private var position: MapCameraPosition = .automatic

    var body: some View {
        let stops = trip.liveStops.filter { $0.lat != nil && $0.lon != nil }
        let stopCoords = stops.map { CLLocationCoordinate2D(latitude: $0.lat!, longitude: $0.lon!) }
        let photos = trip.photos.filter { !$0.isHidden && $0.lat != nil && $0.lon != nil }
            .sorted { ($0.takenAt ?? .distantPast) < ($1.takenAt ?? .distantPast) }
        let shownPhotos = MemoryOrganizer.pick(photos, limit: 150) { $0.isFavorite }
        let path = chronologicalPath(photos)
        Map(position: $position) {
            if stopCoords.count >= 2 {
                MapPolyline(coordinates: stopCoords)
                    .stroke(Lune.tripColor(hue: trip.themeHue), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            }
            if path.count >= 2 {
                MapPolyline(coordinates: path)
                    .stroke(Lune.coral.opacity(0.85), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round, dash: [5, 5]))
            }
            ForEach(Array(stops.enumerated()), id: \.element.id) { i, s in
                Annotation(s.name, coordinate: CLLocationCoordinate2D(latitude: s.lat!, longitude: s.lon!), anchor: .center) {
                    Text("\(i + 1)").font(.caption.weight(.bold)).foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background(Lune.tripColor(hue: trip.themeHue).gradient, in: .circle)
                        .overlay(Circle().stroke(.white, lineWidth: 2))
                        .shadow(radius: 3)
                        .accessibilityLabel(Text("Stop \(i + 1): \(s.name)"))
                }
            }
            ForEach(shownPhotos) { p in
                Annotation("", coordinate: CLLocationCoordinate2D(latitude: p.lat!, longitude: p.lon!), anchor: .bottom) {
                    Button { openPhotos(photos, p) } label: {
                        MemoryPhotoImage(photo: p, pixel: 120)
                            .frame(width: p.isFavorite ? 46 : 36, height: p.isFavorite ? 46 : 36)
                            .clipShape(.rect(cornerRadius: 9, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(.white, lineWidth: 2))
                            .shadow(color: .black.opacity(0.3), radius: 3, y: 2)
                    }
                    .buttonStyle(.plain)
                }
                .annotationTitles(.hidden)
            }
        }
        .mapStyle(.standard(elevation: .realistic, emphasis: .muted, pointsOfInterest: .excludingAll))
        .mapControls {
            MapCompass()
            MapScaleView()
        }
    }

    /// Located photos and plans in time order (the path you actually took through each day).
    private func chronologicalPath(_ photos: [MemoryPhoto]) -> [CLLocationCoordinate2D] {
        var items: [(Date, CLLocationCoordinate2D)] = photos.compactMap { p in
            guard let t = p.takenAt, let lat = p.lat, let lon = p.lon else { return nil }
            return (t, CLLocationCoordinate2D(latitude: lat, longitude: lon))
        }
        let now = Date()
        for e in trip.liveEvents where e.status != .cancelled && !e.kind.isTransport {
            guard let t = e.startAt, t < now, let lat = e.location?.lat, let lon = e.location?.lon else { continue }
            items.append((t, CLLocationCoordinate2D(latitude: lat, longitude: lon)))
        }
        return items.sorted { $0.0 < $1.0 }.map(\.1)
    }
}
