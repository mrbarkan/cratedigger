extension Double {
    /// A running playback time: `asClockHMS` of the whole seconds gone by, so
    /// a clock never shows a second that has not finished.
    var asElapsedClock: String {
        // `max` in this order also turns NaN into 0.
        Swift.max(0, self).rounded(.down).asClockHMS
    }
}
