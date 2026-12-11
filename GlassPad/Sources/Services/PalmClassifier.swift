import CoreGraphics
import Foundation

/// One trackpad contact: stable identity, normalized position, and (when available) contact geometry.
struct TouchContact: Equatable, Sendable {
    let id: Int
    let position: CGPoint
    /// Relative contact surface (hardware units). `nil` when no area source is available.
    var area: Float? = nil
    var major: Float? = nil
    var minor: Float? = nil
}

/// Separates intentional fingers from resting palms using contact surface, shape, timing and motion intent.
///
/// A palm verdict is sticky for the lifetime of a touch so a palm can never flip into a finger mid-gesture.
/// Area and shape are judged relative to a learned finger baseline, so no absolute hardware calibration is needed.
struct PalmClassifier: Sendable {
    private struct Track: Sendable {
        let firstSeen: TimeInterval
        var last: CGPoint
        var travel: CGFloat
        var isPalm: Bool
    }

    private var tracks: [Int: Track] = [:]
    private var baselineArea: Float?
    private var baselineMajor: Float?

    mutating func reset() {
        tracks.removeAll(keepingCapacity: true)
    }

    /// Returns only the contacts judged to be intentional fingers.
    mutating func accept(_ contacts: [TouchContact], timestamp: TimeInterval) -> [TouchContact] {
        let liveIDs = Set(contacts.map(\.id))
        tracks = tracks.filter { liveIDs.contains($0.key) }

        for contact in contacts {
            if var track = tracks[contact.id] {
                track.travel += hypot(contact.position.x - track.last.x, contact.position.y - track.last.y)
                track.last = contact.position
                tracks[contact.id] = track
            } else {
                tracks[contact.id] = Track(firstSeen: timestamp, last: contact.position, travel: 0, isPalm: false)
            }
        }

        updateBaselines(contacts)

        guard contacts.count >= 3 else {
            return contacts.filter { tracks[$0.id]?.isPalm != true }
        }

        let areas = contacts.compactMap(\.area).sorted()
        let medianArea: Float? = areas.count >= 3 ? areas[areas.count / 2] : nil

        for contact in contacts {
            guard var track = tracks[contact.id], !track.isPalm else { continue }
            let score = palmScore(for: contact, track: track, contacts: contacts, timestamp: timestamp, medianArea: medianArea)
            if score >= 1.0 {
                track.isPalm = true
                tracks[contact.id] = track
            }
        }

        return contacts.filter { tracks[$0.id]?.isPalm != true }
    }

    private func palmScore(
        for contact: TouchContact,
        track: Track,
        contacts: [TouchContact],
        timestamp: TimeInterval,
        medianArea: Float?
    ) -> Double {
        var score = 0.0

        // Surface area: a palm touches far more of the glass than a fingertip.
        if let area = contact.area, area > 0 {
            if let baseline = baselineArea, area > baseline * 2.1 {
                score += 1.0
            } else if let median = medianArea, area > median * 3.0 {
                score += 1.0
            }
        }

        // Shape: palms and heels are broad or strongly elongated compared with a round fingertip.
        if let major = contact.major, let minor = contact.minor, minor > 0 {
            if major / minor > 2.3 { score += 0.5 }
            if let baselineMajor, major > baselineMajor * 1.8 { score += 0.5 }
        }

        let others = contacts.filter { $0.id != contact.id }
        guard !others.isEmpty else { return score }

        var sumX: CGFloat = 0
        var sumY: CGFloat = 0
        for other in others {
            sumX += other.position.x
            sumY += other.position.y
        }
        let centroid = CGPoint(x: sumX / CGFloat(others.count), y: sumY / CGFloat(others.count))
        let distanceToCluster = hypot(contact.position.x - centroid.x, contact.position.y - centroid.y)

        // Position: isolated contact in the heel / edge zone.
        let inEdgeZone = contact.position.x < 0.06 || contact.position.x > 0.94 || contact.position.y < 0.065
        if inEdgeZone {
            let nearest = others
                .map { hypot(contact.position.x - $0.position.x, contact.position.y - $0.position.y) }
                .min() ?? 0
            if nearest > 0.26 || distanceToCluster > 0.34 {
                score += 1.0
            }
        }

        // Intent: timing and motion relative to the rest of the hand.
        let age = timestamp - track.firstSeen
        let otherTracks = others.compactMap { tracks[$0.id] }
        let earliestOther = otherTracks.map(\.firstSeen).min() ?? timestamp
        let movingOthers = otherTracks.filter { $0.travel > 0.04 }.count

        // Resting before the fingers arrived and still not moving: a hand resting on the pad.
        // Fingers of one deliberate gesture land within ~0.3 s of each other, so a longer head start is conclusive.
        if track.travel < 0.012, age > 0.12, earliestOther >= track.firstSeen + 0.12 {
            score += earliestOther >= track.firstSeen + 0.30 ? 1.0 : 0.7
        }

        // Stationary while two or more other touches are moving: not part of the gesture.
        if track.travel < 0.015, age > 0.06, movingOthers >= 2 {
            score += 0.5
        }

        // Lands far from a hand cluster that has already been moving for a while: a stray brush.
        if age < 0.12,
           distanceToCluster > 0.30,
           !otherTracks.isEmpty,
           otherTracks.allSatisfy({ timestamp - $0.firstSeen > 0.25 && $0.travel > 0.03 }) {
            score += 1.0
        }

        return score
    }

    private mutating func updateBaselines(_ contacts: [TouchContact]) {
        let candidates = contacts.filter { tracks[$0.id]?.isPalm != true }
        if let sample = candidates.compactMap(\.area).filter({ $0 > 0 }).min() {
            baselineArea = Self.adapt(baselineArea, toward: sample)
        }
        if let sample = candidates.compactMap(\.major).filter({ $0 > 0 }).min() {
            baselineMajor = Self.adapt(baselineMajor, toward: sample)
        }
    }

    /// Adapts quickly downward (a smaller touch is almost certainly a finger) and slowly upward.
    private static func adapt(_ baseline: Float?, toward sample: Float) -> Float {
        guard let baseline else { return sample }
        if sample < baseline { return baseline * 0.7 + sample * 0.3 }
        if sample <= baseline * 1.6 { return baseline * 0.95 + sample * 0.05 }
        return baseline
    }
}
