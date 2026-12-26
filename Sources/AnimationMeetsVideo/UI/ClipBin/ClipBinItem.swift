import CoreMedia
import Foundation

/// One clip as the clip bin's drawer shows it: the clip, its file, and the
/// markers standing before it where a season, an episode or a file with
/// neither begins, which split the row.
struct ClipBinItem: Identifiable, Equatable {
    enum Marker: Hashable {
        /// Only with clips of more than one series in the bin.
        case series(String)
        case season(Int)
        case episode(Int)
        /// A file with no season or episode, or with those of the file
        /// before it, by its name.
        case file(String)

        var text: String {
            switch self {
            case .series(let name), .file(let name): name
            case .season(let number): MediaInfo.seasonLabel(number)
            case .episode(let number): MediaInfo.episodeLabel(number)
            }
        }
    }

    let clip: BinClip
    let media: MediaClip
    var markers: [Marker] = []

    var id: UUID { clip.id }

    /// The clip as the browser's filmstrips draw one.
    var entry: BrowserEntry {
        BrowserEntry(id: .asset(media.id), clip: media, start: clip.start, duration: clip.duration)
    }

    /// The bin's clips in the order it shows them, with their markers.
    static func items(of project: EditingProject) -> [ClipBinItem] {
        let clips = project.orderedClipBin.compactMap { clip in
            project.mediaClip(id: clip.assetID).map { ClipBinItem(clip: clip, media: $0) }
        }
        let namesSeries = Set(clips.map { $0.media.info.series.map(MediaInfo.seriesKey) }).count > 1
        var items: [ClipBinItem] = []
        for var item in clips {
            item.markers = markers(before: item.media, after: items.last?.media, namesSeries: namesSeries)
            items.append(item)
        }
        return items
    }

    /// What begins at a clip of `media` coming after one of `previous`.
    static func markers(before media: MediaClip, after previous: MediaClip?, namesSeries: Bool) -> [Marker] {
        guard media.id != previous?.id else { return [] }
        let info = media.info
        var markers: [Marker] = []
        // Another series starts its seasons over, and another season its
        // episodes, so each is said again though its number is the same.
        var begins = previous == nil || info.series.map(MediaInfo.seriesKey) != previous?.info.series.map(MediaInfo.seriesKey)
        if begins, namesSeries, let series = info.series { markers.append(.series(series)) }
        begins = begins || info.season != previous?.info.season
        if begins, let season = info.season { markers.append(.season(season)) }
        begins = begins || info.episode != previous?.info.episode
        if begins, let episode = info.episode { markers.append(.episode(episode)) }
        // By its name too where the numbers don't tell it from the file
        // before: another part of one episode.
        if (info.season == nil && info.episode == nil) || markers.isEmpty { markers.append(.file(media.name)) }
        return markers
    }

    /// What VoiceOver calls it: "Pilot, season 1, episode 5, 00:04:12".
    var spokenName: String {
        [media.name, media.info.spokenLabel, ClipsTabModel.durationText(entry)].compactMap { $0 }.joined(separator: ", ")
    }
}
