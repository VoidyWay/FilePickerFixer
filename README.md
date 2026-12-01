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

The picker names its host app with `-[DOCConfiguration setHostIdentifier:]`, which UIKit
fills in with the bundle ID. The system checks that against the signed
`application-identifier` entitlement (`<TEAMID>.<appID>`). When the bundle ID and the
signed app ID differ, the check fails and the picker shows or returns nothing.

### What the dylib does

On load it:

1. Reads `application-identifier` from its own signature (`SecTaskCopyValueForEntitlement`).
2. Strips the team prefix to get the signed app ID.
3. Does nothing if the entitlement is missing, is a wildcard, or already matches the bundle ID.
4. Otherwise swaps `-[DOCConfiguration setHostIdentifier:]` so that when it is given the
   bundle ID it receives the signed app ID instead. Any other value passes through unchanged.

If `DOCConfiguration` or the method is missing on some iOS version, it logs one line and
does nothing. It has no Substrate/ElleKit dependency, so it works when injected with no
tweak loader, and it is safe inside app extensions (they run the same check).

The same approach is used by LiveContainer (`TweakLoader/DocumentPicker.m`).

## Usage

1. Download `FilePickerFixer.dylib` from [Releases](../../releases).
2. In your signer, inject it into the app (Feather: *Tweaks → add .dylib*; ESign: *Inject
   library*). Your signer re-signs it along with the app.
3. Sign as usual. Look for `[FilePickerFixer] hostIdentifier <bundle ID> -> <app ID>` in the
   device log to confirm it is active.

You don't need it if you sign with "use profile's bundle ID" or with a wildcard profile.

## Building

Requires Xcode.

```bash
make                # build/FilePickerFixer.dylib (arm64 + arm64e, iOS 15+, ad-hoc signed)
make test           # unit tests for the ID logic, run on the Mac
make sample         # sample app for the iOS Simulator (build/sim/FPFSample.app)
make sample-device  # sample app IPA for devices (build/device/FPFSample.ipa)
```

Pushing a `v*` tag builds the dylib on GitHub Actions and attaches it to the release.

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

MIT
