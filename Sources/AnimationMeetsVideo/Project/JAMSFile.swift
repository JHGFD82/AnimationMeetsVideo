import Foundation

/// A song's annotations in JAMS, the JSON Annotated Music Specification
/// (https://jams.readthedocs.io), which other music software reads too.
/// Only the parts the app writes and reads; see docs/beat-library.md.
struct JAMSFile: Codable {
    struct Metadata: Codable {
        var title: String?
        var duration: Double?
        var identifiers: [String: String]?
        var jamsVersion: String? = "0.3.4"

        enum CodingKeys: String, CodingKey {
            case title, duration, identifiers
            case jamsVersion = "jams_version"
        }

        init(title: String?, duration: Double?, identifiers: [String: String]) {
            self.title = title
            self.duration = duration
            self.identifiers = identifiers
        }

        /// Others' files may keep anything under `identifiers`.
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            title = try? values.decode(String.self, forKey: .title)
            duration = try? values.decode(Double.self, forKey: .duration)
            identifiers = try? values.decode([String: String].self, forKey: .identifiers)
            jamsVersion = try? values.decode(String.self, forKey: .jamsVersion)
        }
    }

    enum Value: Codable, Equatable {
        case number(Double)
        case text(String)
        /// Null, or a kind of value the app doesn't read.
        case other

        init(from decoder: Decoder) throws {
            let value = try decoder.singleValueContainer()
            if let number = try? value.decode(Double.self) { self = .number(number) }
            else if let text = try? value.decode(String.self) { self = .text(text) }
            else { self = .other }
        }

        func encode(to encoder: Encoder) throws {
            var value = encoder.singleValueContainer()
            switch self {
            case .number(let number): try value.encode(number)
            case .text(let text): try value.encode(text)
            case .other: try value.encodeNil()
            }
        }
    }

    /// All four are required by the specification, `confidence` as null
    /// where there is none.
    struct Observation: Codable {
        var time: Double
        var duration: Double = 0
        var value: Value
        var confidence: Value = .other
    }

    struct Annotation: Codable {
        var namespace: String
        var time: Double? = 0
        var duration: Double?
        var metadata = ["annotation_tools": "AnimationMeetsVideo Beat Match", "data_source": "manual"]
        /// Empty for a kind of data the app doesn't read.
        var data: [Observation]

        enum CodingKeys: String, CodingKey {
            case namespace, time, duration, data
            case metadata = "annotation_metadata"
        }

        init(namespace: String, duration: Double, data: [Observation]) {
            self.namespace = namespace
            self.duration = duration
            self.data = data
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            namespace = try values.decode(String.self, forKey: .namespace)
            time = try? values.decode(Double.self, forKey: .time)
            duration = try? values.decode(Double.self, forKey: .duration)
            metadata = [:]
            data = (try? values.decode([Observation].self, forKey: .data)) ?? []
        }
    }

    /// What only the app reads, under its own name in the file's sandbox.
    struct Own: Codable {
        static let currentVersion = 1

        var formatVersion = Self.currentVersion
        /// Where the song was when its beats were saved, from `~` in the
        /// person's home.
        var path: String
        /// When, as ISO 8601.
        var saved: String
        /// The person said the song has no steady beat.
        var noBeat: Bool
        /// The beat map as a project keeps it, but in the file's own time.
        var beatMap: ProjectFile.BeatMapEntry

        static var shape: JSONShape {
            .object(JSONObjectShape(fields: [
                .required("formatVersion", .integer), .required("path", .string), .required("saved", .string),
                .required("noBeat", .bool), .required("beatMap", ProjectFile.ShapeKit.beatMap),
            ]))
        }
    }

    struct Sandbox: Codable {
        var animationMeetsVideo: Own?

        enum CodingKeys: String, CodingKey {
            case animationMeetsVideo = "animation_meets_video"
        }
    }

    var metadata: Metadata
    var annotations: [Annotation]
    var sandbox: Sandbox?

    enum CodingKeys: String, CodingKey {
        case annotations, sandbox
        case metadata = "file_metadata"
    }

    /// The beats any JAMS file gives, in seconds, of its first beat
    /// annotation.
    var beatTimes: [Double] {
        (annotations.first { $0.namespace == "beat" || $0.namespace == "beat_position" }?.data ?? []).map(\.time).sorted()
    }
}
