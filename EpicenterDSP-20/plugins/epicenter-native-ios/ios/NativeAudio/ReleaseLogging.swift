import Foundation

// Release builds must not write the user's library (titles, artists, file paths, URLs) to
// the unified device log, which sysdiagnoses and Console expose. These module-wide shadows
// of print and NSLog keep every existing diagnostic in Debug and Lab builds and turn them
// into no-ops in Release. Log anything Release needs with Logger and `privacy: .private`.
#if DEBUG || EPICENTER_LAB
@inline(__always)
func print(_ items: Any..., separator: String = " ", terminator: String = "\n") {
    Swift.print(items.map { "\($0)" }.joined(separator: separator), terminator: terminator)
}

// Call sites interpolate titles straight into the format string; without arguments the text
// is logged verbatim so a "%@" in a song title cannot be read as a format specifier.
@inline(__always)
func NSLog(_ format: String, _ args: CVarArg...) {
    if args.isEmpty {
        withVaList([format as NSString]) { NSLogv("%@", $0) }
    } else {
        withVaList(args) { NSLogv(format, $0) }
    }
}
#else
@inline(__always)
func print(_ items: Any..., separator: String = " ", terminator: String = "\n") {}

@inline(__always)
func NSLog(_ format: String, _ args: CVarArg...) {}
#endif
