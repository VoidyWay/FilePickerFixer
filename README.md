# FilePickerFixer

A tiny iOS dylib that fixes the Files picker in sideloaded apps that were re-signed
with someone else's provisioning profile but kept their own bundle ID.

## What it fixes

If you sign an IPA with Feather, FlareStore, ESign or similar using an explicit
(non-wildcard) provisioning profile, and leave **"use profile's bundle ID"** off, the app
keeps its original bundle ID while its signature carries the profile's app ID. In that
app, these stop working:

- `UIDocumentPickerViewController`
- SwiftUI `.fileImporter` / `.fileExporter`
- `UIDocumentBrowserViewController`

The picker opens empty, or you pick a file and the app never receives it.

### Why

Two checks use the app's identity, and with a mismatched signature they disagree:

- The picker names its host app with `-[DOCConfiguration setHostIdentifier:]` (and a few
  other DocumentManager classes), which UIKit fills in with the bundle ID. The system checks
  that against the signed `application-identifier` entitlement (`<TEAMID>.<appID>`).
- When a file is opened **in place** (the default for SwiftUI `.fileImporter` and
  `UIDocumentPickerViewController(forOpeningContentTypes:)`), the picker hands the app a
  File Provider bookmark. The picker mints it for the bundle ID, but `fileproviderd`
  resolves it for the signed app ID, so resolution fails with "you don't have permission"
  and the picker calls back with nothing.

### What the dylib does

On load it reads `application-identifier` from its own signature, strips the team prefix,
and does nothing if the entitlement is missing, is a wildcard, or already matches the
bundle ID. Otherwise it:

1. **Host identity:** every class in DocumentManager(Core) that carries a host identifier
   (`DOCConfiguration`, `DOCManagedPermission`, `DOCAppProtectionManager`,
   `DOCEnumerationProperties`, …) gets the signed app ID instead of the bundle ID through
   its setter, getter, initializer and archived value, as does `FINode`'s current host app.
   Classes are found at runtime, so it covers new or renamed classes that keep these
   selectors.
2. **Open in place → import a copy:** file pickers that would open in place
   (`initForOpeningContentTypes:asCopy:NO`, SwiftUI `.fileImporter`, legacy
   `UIDocumentPickerModeOpen`) import a copy instead. The copy lands in the app's
   `tmp/<bundle ID>-Inbox`, which needs no bookmark.
3. **Security scope:** `-[NSURL startAccessingSecurityScopedResource]` returns `YES` for
   files inside the app's own container, so apps that bail out when it returns `NO` still
   accept those copies.
4. **Custom types** (from LiveContainer): if `+[UTType typeWithIdentifier:]` doesn't know a
   type ID, it falls back to the app's own exported/imported declarations in Info.plist.

Exporting (`.fileExporter`, `initForExportingURLs:`) already works and is left as is.

If a class or method is missing on some iOS version, it is skipped (and logged). It has no
Substrate/ElleKit dependency, so it works when injected with no tweak loader, and it is safe
inside app extensions (they run the same check).

### Limitations

- **Folder pickers** (`UTType.folder`, `.directory`, packages) still open in place, because
  UIKit refuses to copy a folder (`folder import is not supported`). With a mismatched
  signature, picking a folder still returns nothing. Sign with "use profile's bundle ID" or
  a wildcard profile if the app needs folder access. (LiveContainer's workaround only stops
  the crash: the picker then lets you choose files, not the folder.)
- Opened files are copies, so edits the app saves go to the copy, not the original.

## Two dylibs

Each release has two files. Inject **one** of them, not both.

| | `FilePickerFixer.dylib` (recommended) | `LiveContainerFilePicker.dylib` |
|---|---|---|
| What it is | This project | Unofficial standalone port of LiveContainer's `TweakLoader/DocumentPicker.m` ([src](src/LiveContainerFilePicker.m)) |
| Host ID fix | Every DocumentManager class that carries it, plus `FINode` | `DOCConfiguration setHostIdentifier:` only |
| Open in place → copy | Files only; the app's own file types are kept | Every picker becomes "any item or folder", imported as a copy |
| Multiple selection | Left as the app set it | Always on |
| `startAccessingSecurityScopedResource` | `YES` for files in the app's container | Always `YES` |
| Folder pickers | Open in place (no crash, still no folder) | Shows files instead of folders (no crash) |
| Custom types | Info.plist fallback | Info.plist fallback |

Both do nothing unless the signed app ID differs from the bundle ID. The LiveContainer port
isn't affiliated with or endorsed by the LiveContainer project; the original runs only
inside LiveContainer.

## Usage

1. Download `FilePickerFixer.dylib` from [Releases](../../releases) (or
   `LiveContainerFilePicker.dylib`, see [Two dylibs](#two-dylibs)).
2. In your signer, inject it into the app (Feather: *Tweaks → add .dylib*; ESign: *Inject
   library*). Your signer re-signs it along with the app.
3. Sign as usual. Look for `[FilePickerFixer] hostIdentifier <bundle ID> -> <app ID>` in the
   device log to confirm it is active, and `opening … as a copy instead of in place` when
   the picker opens.

You don't need it if you sign with "use profile's bundle ID" or with a wildcard profile.

## Building

Requires Xcode.

```bash
make                # build/FilePickerFixer.dylib and build/LiveContainerFilePicker.dylib
                    # (arm64 + arm64e, iOS 15+, ad-hoc signed)
make test           # unit tests for the ID logic, run on the Mac
make sample         # sample app for the iOS Simulator (build/sim/FPFSample.app)
make sample-device  # sample app IPA for devices (build/device/FPFSample.ipa)
```

Pushing a `v*` tag builds both dylibs on GitHub Actions and attaches them to the release.

## Sample app

`SampleApp/` is a minimal app that links the dylib, opens a `UIDocumentPickerViewController`
and logs the `hostIdentifier` the picker ends up with:

```
[FilePickerFixer] hostIdentifier com.example.fpfsample -> com.example.someoneelse
[FPFSample] setHostIdentifier: called with com.example.fpfsample -> hostIdentifier = com.example.someoneelse
```

The simulator build embeds a mismatched `application-identifier`
(`SampleApp/Sample.entitlements`) so the fix runs there. To try it on a device, sign
`FPFSample.ipa` with someone else's explicit profile without changing the bundle ID.
Pass `-autoOpen YES` as a launch argument to open the picker on launch.

## License

Copyright (c) 2026 VoidyWay

FilePickerFixer is free software: you can redistribute it and/or modify it under the terms
of the GNU Affero General Public License as published by the Free Software Foundation,
either version 3 of the License, or (at your option) any later version. See [LICENSE](LICENSE).

If you ship an app or service that includes a modified version of the dylib, you must make
its source available under the same license.

`src/LiveContainerFilePicker.m` is derived from [LiveContainer](https://github.com/LiveContainer/LiveContainer)
(© LiveContainer contributors) and is licensed under AGPL-3.0.
