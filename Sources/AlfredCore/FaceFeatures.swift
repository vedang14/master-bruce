import CoreGraphics
import CoreVideo
import Foundation
import Vision

/// The numbers we keep from one camera frame. No image data survives past this point.
public enum Feature: Int, CaseIterable {
    case yaw, pitch, roll            // head pose, radians
    case faceX, faceY, eyeDistance   // where you sit, as a fraction of the frame
    case noseX, noseY                // nose relative to the eyes: a second, geometric head-pose cue
    case pupilX, pupilY, eyeOpen     // where the eyes point inside the head

    /// Smallest spread treated as meaningful when standardising. Seat position barely varies during
    /// calibration, so without a floor the model would lean on it and break when you shift in your chair.
    var minScale: Double {
        switch self {
        case .yaw, .pitch: return 0.05
        case .roll: return 0.15
        case .faceX, .faceY: return 0.15
        case .eyeDistance: return 0.05
        case .noseX, .noseY: return 0.05
        case .pupilX, .pupilY, .eyeOpen: return 0.03
        }
    }

    /// Features that decide whether you are looking at any screen at all.
    static let gate: [Feature] = [.yaw, .pitch, .noseX, .noseY]
}

public final class FaceFeatureExtractor {
    private let sequence = VNSequenceRequestHandler()

    public init() {}

    public func extract(from buffer: CVPixelBuffer) -> [Double]? {
        let size = CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        return extract(imageSize: size) { try self.sequence.perform($0, on: buffer) }
    }

    public func extract(from image: CGImage) -> [Double]? {
        let size = CGSize(width: image.width, height: image.height)
        return extract(imageSize: size) { try self.sequence.perform($0, on: image) }
    }

    private func extract(imageSize: CGSize, perform: ([VNRequest]) throws -> Void) -> [Double]? {
        let detect = VNDetectFaceRectanglesRequest()
        detect.revision = VNDetectFaceRectanglesRequestRevision3 // continuous yaw and pitch
        guard (try? perform([detect])) != nil,
              let face = detect.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width }) // nearest person
        else { return nil }

        let landmarks = VNDetectFaceLandmarksRequest()
        landmarks.inputFaceObservations = [face]
        guard (try? perform([landmarks])) != nil,
              let marks = landmarks.results?.first?.landmarks,
              let yaw = face.yaw?.doubleValue,
              let pitch = face.pitch?.doubleValue,
              let roll = face.roll?.doubleValue,
              let eyeA = marks.leftEye, let eyeB = marks.rightEye,
              let pupilA = marks.leftPupil, let pupilB = marks.rightPupil,
              let nose = marks.nose
        else { return nil }

        func points(_ region: VNFaceLandmarkRegion2D) -> [CGPoint] { region.pointsInImage(imageSize: imageSize) }

        var eyes = [(points(eyeA), mean(points(pupilA))), (points(eyeB), mean(points(pupilB)))]
        eyes.sort { mean($0.0).x < mean($1.0).x }
        let a = mean(eyes[0].0), b = mean(eyes[1].0)
        let distance = hypot(b.x - a.x, b.y - a.y)
        guard distance > 8 else { return nil }

        // Measure everything in a frame aligned with the eye line, in units of eye distance.
        let angle = atan2(b.y - a.y, b.x - a.x)
        let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        func local(_ p: CGPoint) -> CGPoint {
            let dx = p.x - mid.x, dy = p.y - mid.y
            return CGPoint(x: (dx * cos(angle) + dy * sin(angle)) / distance,
                           y: (-dx * sin(angle) + dy * cos(angle)) / distance)
        }

        var pupilX = 0.0, pupilY = 0.0, open = 0.0
        for (outline, pupil) in eyes {
            let o = outline.map(local), p = local(pupil)
            guard let left = o.min(by: { $0.x < $1.x }), let right = o.max(by: { $0.x < $1.x }),
                  let low = o.map(\.y).min(), let high = o.map(\.y).max(), right.x - left.x > 0.01
            else { return nil }
            let width = right.x - left.x
            pupilX += (p.x - (left.x + right.x) / 2) / width / 2
            pupilY += (p.y - (left.y + right.y) / 2) / width / 2
            open += (high - low) / width / 2
        }
        let n = local(mean(points(nose)))

        let values: [Double] = [yaw, pitch, roll,
                                mid.x / imageSize.width, mid.y / imageSize.height, distance / imageSize.width,
                                n.x, n.y, pupilX, pupilY, open]
        return values.allSatisfy(\.isFinite) ? values : nil
    }

    private func mean(_ p: [CGPoint]) -> CGPoint {
        let n = CGFloat(max(p.count, 1))
        return CGPoint(x: p.reduce(0) { $0 + $1.x } / n, y: p.reduce(0) { $0 + $1.y } / n)
    }
}
