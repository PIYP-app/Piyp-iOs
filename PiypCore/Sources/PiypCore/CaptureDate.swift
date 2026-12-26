import Foundation

/// Reads when a photo was taken, from its name or from its metadata.
public enum CaptureDate {
    /// Understands names such as `IMG_20230812_184501.jpg`, `2023-08-12 18.45.01.heic` or
    /// `PXL_20230812.jpg`. They give the local time of the place, so the result is approximate.
    static func fromFileName(_ name: String, timeZone: TimeZone) -> Date? {
        let pattern = #/(?:^|[^0-9])((?:19|20)[0-9]{2})[-_.]?([0-9]{2})[-_.]?([0-9]{2})(?:[-_. T]*([0-9]{2})[-_.:h]?([0-9]{2})[-_.:m]?([0-9]{2}))?/#
        guard let match = name.firstMatch(of: pattern) else { return nil }
        return date(
            [match.1, match.2, match.3, match.4 ?? "12", match.5 ?? "00", match.6 ?? "00"].map { Int($0)! },
            timeZone: timeZone)
    }

    /// - Parameters:
    ///   - text: EXIF `DateTimeOriginal`, for example `2023:08:12 18:45:01`.
    ///   - fraction: EXIF `SubsecTimeOriginal`, the digits after the decimal point.
    ///   - offset: EXIF `OffsetTimeOriginal`, for example `+02:00`. Cameras often leave it out.
    ///   - satelliteDate: EXIF `GPSDateStamp` in UTC, for example `2023:08:12`.
    ///   - satelliteTime: EXIF `GPSTimeStamp` in UTC, for example `16:45:01`.
    ///   - timeZone: Used when the file says nothing about its time zone.
    public static func fromEXIF(
        _ text: String, fraction: String?, offset: String?, satelliteDate: String? = nil,
        satelliteTime: String? = nil, timeZone: TimeZone = .current
    ) -> Date? {
        let numbers = text.split(whereSeparator: { ": ".contains($0) }).compactMap { Int($0) }
        guard numbers.count == 6 else { return nil }
        let zone = offset.flatMap(Self.timeZone)
            ?? Self.timeZone(local: numbers, satelliteDate: satelliteDate, satelliteTime: satelliteTime)
            ?? timeZone
        let seconds = fraction.flatMap { Double("0." + $0.trimmingCharacters(in: .whitespaces)) } ?? 0
        return date(numbers, timeZone: zone)?.addingTimeInterval(seconds)
    }

    private static func timeZone(_ offset: String) -> TimeZone? {
        guard let match = offset.wholeMatch(of: #/([+-])([0-9]{2}):([0-9]{2})/#) else { return nil }
        let seconds = Int(match.2)! * 3600 + Int(match.3)! * 60
        return TimeZone(secondsFromGMT: match.1 == "-" ? -seconds : seconds)
    }

    /// The time zone is the difference between the clock of the camera and the time of the satellites.
    private static func timeZone(local: [Int], satelliteDate: String?, satelliteTime: String?) -> TimeZone? {
        guard let satelliteDate, let satelliteTime else { return nil }
        let numbers = "\(satelliteDate):\(satelliteTime)".split(separator: ":").compactMap { Double($0) }.map { Int($0) }
        guard numbers.count == 6, let local = date(local, timeZone: .gmt),
              let universal = date(numbers, timeZone: .gmt)
        else { return nil }
        let difference = local.timeIntervalSince(universal)
        let quarter = 15 * 60.0
        let offset = (difference / quarter).rounded() * quarter
        // The position may have been measured well before the photo, which would give a wrong zone.
        guard abs(difference - offset) <= 120, (-12 * 3600...14 * 3600).contains(offset) else { return nil }
        return TimeZone(secondsFromGMT: Int(offset))
    }

    /// Nil when the numbers are not a real date: a camera without a clock writes zeros.
    private static func date(_ numbers: [Int], timeZone: TimeZone) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let components = DateComponents(
            year: numbers[0], month: numbers[1], day: numbers[2],
            hour: numbers[3], minute: numbers[4], second: numbers[5])
        guard numbers[0] > 0, let date = calendar.date(from: components) else { return nil }
        let result = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return result == components ? date : nil
    }
}
