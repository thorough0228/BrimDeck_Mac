import Darwin
import Foundation

// Called only after the staged app has passed signing and offline checks.
func refuse(_ message: String) -> Never {
    fputs("MacDeck build: " + message + "\n", stderr)
    exit(1)
}

func kind(_ path: String) -> mode_t? {
    var info = stat()
    if lstat(path, &info) == 0 { return info.st_mode & S_IFMT }
    if errno == ENOENT { return nil }
    refuse("cannot inspect output path")
}

func validate(_ path: String) {
    for suffix in ["", "/Contents", "/Contents/MacOS"] {
        guard kind(path + suffix) == S_IFDIR else { refuse("unexpected bundle directory or symbolic link") }
    }
    let plist = path + "/Contents/Info.plist"
    let binary = path + "/Contents/MacOS/MacDeck"
    guard kind(plist) == S_IFREG, kind(binary) == S_IFREG, access(binary, X_OK) == 0,
          let data = try? Data(contentsOf: URL(fileURLWithPath: plist)),
          let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
          info["CFBundleIdentifier"] as? String == "app.macdeck.island",
          info["CFBundleName"] as? String == "MacDeck",
          info["CFBundlePackageType"] as? String == "APPL",
          info["CFBundleExecutable"] as? String == "MacDeck" else {
        refuse("refusing to replace a bundle that cannot be identified as MacDeck")
    }
}

guard CommandLine.arguments.count == 2 else { refuse("expected private build directory") }
let dest = FileManager.default.currentDirectoryPath + "/dist"
let stage = CommandLine.arguments[1]
guard kind(dest) == S_IFDIR, stage.hasPrefix(dest + "/.macdeck-build."),
      !stage.dropFirst(dest.count + 1).contains("/"), kind(stage) == S_IFDIR else {
    refuse("unexpected staging path")
}
let source = stage + "/MacDeck.app"
let output = dest + "/MacDeck.app"
validate(source)
let existing = kind(output) != nil
if existing { validate(output) }
let flags = UInt32(existing ? RENAME_SWAP : RENAME_EXCL) | UInt32(RENAME_NOFOLLOW_ANY)
guard renamex_np(source, output, flags) == 0 else { refuse("atomic bundle replacement failed (errno \(errno))") }
