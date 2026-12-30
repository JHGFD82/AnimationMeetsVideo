import CoreVideo

extension CVReadOnlyPixelBuffer {
    /// The buffer itself, for Core Image and the C calls that take one. It
    /// keeps the picture's memory as long as it is held. Only to be read,
    /// but by the one who made it, before anyone else has it.
    var unsafeBuffer: CVPixelBuffer {
        withUnsafeBuffer { HandedOver(value: $0) }.value
    }
}
