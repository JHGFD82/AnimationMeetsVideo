import CoreMedia

/// The times pictures of one file at one size were made at, in order, each
/// once, to find the one nearest a time when that time has none.
///
/// The pictures themselves are a cache's, which lets them go without
/// saying so. A search asks for each picture it comes to and forgets the
/// times of those gone, so it looks past each only once.
struct PictureTimes {
    private(set) var times: [CMTime] = []

    /// How many of the times are at or before `time`.
    private func count(through time: CMTime) -> Int {
        var low = 0, high = times.count
        while low < high {
            let middle = (low + high) / 2
            if times[middle] <= time { low = middle + 1 } else { high = middle }
        }
        return low
    }

    mutating func insert(_ time: CMTime) {
        let index = count(through: time)
        if index > 0, times[index - 1] == time { return }
        times.insert(time, at: index)
    }

    /// The picture of the last time at or before `time`, or, with none
    /// there, of the first after it. `picture` gives the one kept of a time.
    mutating func lastOrNext<Picture>(from time: CMTime, _ picture: (CMTime) -> Picture?) -> Picture? {
        var index = count(through: time)
        while index > 0 {
            index -= 1
            if let found = picture(times[index]) { return found }
            times.remove(at: index)
        }
        // None before is left, so the first of all is the first after.
        while let next = times.first {
            if let found = picture(next) { return found }
            times.removeFirst()
        }
        return nil
    }

    /// The picture nearest `time`, before it or after, and the time it is of.
    mutating func nearest<Picture>(to time: CMTime, _ picture: (CMTime) -> Picture?) -> (picture: Picture, time: CMTime)? {
        var after = count(through: time)
        while !times.isEmpty {
            let before = after - 1
            let takesBefore = after == times.count
                || before >= 0 && abs((times[before] - time).seconds) <= abs((times[after] - time).seconds)
            let index = takesBefore ? before : after
            if let found = picture(times[index]) { return (found, times[index]) }
            times.remove(at: index)
            if takesBefore { after = before }
        }
        return nil
    }
}
