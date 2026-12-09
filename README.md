# [SelfControl][website]

<p align="center">
    <img src="./.github/docs/screenshot.png" />
</p>

## About

SelfControl is a free and open-source application for macOS that lets you block **your own** access to distracting websites, your mail servers, or anything else on the Internet. Just set a period of time to block for, add sites to your blocklist, and click "Start Block". Until that timer expires, you will be unable to access those sites—even if you restart your computer or delete the application.

## Credits

Developed by [Charlie Stigler](http://charliestigler.com), [Steve Lambert](http://visitsteve.com), and [others](https://github.com/SelfControlApp/selfcontrol/graphs/contributors). Your contributions very welcome!

SelfControl is now available in 12 languages thanks to [the fine translators credited here](https://github.com/SelfControlApp/selfcontrol/wiki/Translation-Credits).

## License

SelfControl is free software under the GPL. See [this file](./COPYING) for more details.

## Building For Development

Users should always download the latest version of SelfControl from [our website][website]. If you want to contribute to SelfControl, you'll need to learn to build it for development. This can only be done on a Mac running a modern version of macOS.

Requirements: an Apple Silicon Mac running macOS 14 or later, and a recent Xcode.

1. Clone the repo with its submodule: `git clone --recursive <repo-url>` (or run `git submodule update --init` in an existing clone).
2. Optional: copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig` (gitignored) to set your signing team and a Sentry DSN. Without it, builds are signed ad-hoc ("Sign to Run Locally") and error reporting is disabled.
3. Open `SelfControl.xcodeproj`. Dependencies (Sentry, MASPreferences) are fetched automatically by Swift Package Manager. LetsMove is vendored in `Vendor/LetsMove`. CocoaPods is no longer used.
4. Build the `SelfControl` scheme, or from the command line: `xcodebuild -project SelfControl.xcodeproj -scheme SelfControl build`.

**Don't run blocks or the test suite on a Mac where you rely on a real SelfControl block.** Starting a block, installing the helper daemon and changing `/etc/hosts` or pf are system-wide. Test those in a macOS virtual machine (for example with [Tart](https://github.com/cirruslabs/tart)); `Tools/vm/` has scripts for that.

### Project layout

| Folder | What's in it |
|---|---|
| `App/` | The SelfControl app; `App/Resources/` holds the xibs, translations (`*.lproj`), icons and other app resources |
| `CLI/` | `selfcontrol-cli`, the command-line tool |
| `Common/` | Code shared by several targets: settings, XPC client, error handling, `BlockManagement/` (hosts file and pf blocking), `Utility/` |
| `Daemon/` | `selfcontrold`, the root helper daemon that applies and enforces blocks |
| `Killer/` | SelfControl Killer, the emergency tool that removes a block (`App/`) and its root helper (`Helper/`) |
| `Tests/` | Unit tests |
| `Vendor/` | Third-party code: ArgumentParser (git submodule), Sparkle.framework, LetsMove |
| `Config/` | Shared build settings (`Base.xcconfig`) and the template for your local overrides |
| `Tools/` | VM test scripts (`vm/`) and upstream's release script (`release/`) |
| `docs/` | Design notes and icon source files |

[website]: https://selfcontrolapp.com/
