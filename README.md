# CloudShelf

CloudShelf is a Flutter desktop client for browsing S3-compatible storage and
Google Drive. It supports folder navigation, file uploads, and downloads on
Windows and Linux.

## Run on Windows

Install Flutter and Visual Studio with the **Desktop development with C++**
workload, then run:

```powershell
flutter pub get
flutter run -d windows
```

Create a release build with:

```powershell
flutter build windows --release
```

## Run on Linux

On Ubuntu or Debian, install Flutter and the Linux desktop build dependencies:

```bash
sudo apt update
sudo apt install clang cmake ninja-build pkg-config libgtk-3-dev libsecret-1-dev
```

Then run or build the application:

```bash
flutter pub get
flutter run -d linux
flutter build linux --release
```

Linux credential storage uses **libsecret** and requires an unlocked desktop
keyring service, such as GNOME Keyring or KDE Wallet. File dialogs use the
desktop's XDG File Chooser portal; a portal implementation should be available
in the desktop session.

## Automated releases

Increase the `x.y.z` version in `pubspec.yaml` and push the change to `main`.
GitHub Actions builds Windows and Linux release archives and publishes them on a
GitHub Release tagged `vX.Y.Z`. Changing only the `+build` number does not
trigger a release.

Open **Help & setup** in the app sidebar for the same provider and transfer
instructions.

## Connect S3-compatible storage

Open **Provider settings** and enter the region, bucket name, access key ID,
secret access key, and (if using temporary credentials) session token. Leave
**Custom endpoint URL** blank for Amazon S3; for another S3-compatible provider,
enter its HTTP or HTTPS endpoint URL. The client uses path-style bucket
addressing. The credentials need permission to list the bucket and read/write
its objects. Use least-privilege credentials scoped to the bucket and paths the
client should access.

To connect additional storage accounts or buckets, choose **Add S3 account** in
the header and save a separate named profile. Use the account dropdown to switch
profiles; removing one only deletes that profile's saved credentials from this
device. Existing S3 settings are migrated to a profile automatically.

Use **Import** and **Export** in the sidebar to back up or restore provider
settings. The JSON file contains all S3 profiles and Google OAuth client setup,
including secrets, but does not contain signed-in Google accounts. Importing
replaces saved provider settings; only import files you trust and keep exports
secure.

## Connect Google Drive

1. In Google Cloud Console, create a project and enable the **Google Drive API**.
2. Configure the OAuth consent screen for your organization or test users.
3. Create an OAuth client ID with application type **Desktop app**.
4. Enter the client ID and client secret from the downloaded client JSON in
   **Provider settings**, select Google Drive, and choose **Connect Google**.
   Sign-in opens in the system browser and returns through a temporary loopback
   connection on this computer. Credentials are stored in the device's secure
   storage.
5. To add more accounts, choose **Add Google Drive account** in the header and
   sign in with a different Google account. Use the account dropdown to switch
   between connected drives; removing an account only clears its saved session
   from this device.

The client requests Drive access to list, upload, and download files. Google
Workspace documents and spreadsheets download as PDF files. Drive shortcuts
resolve to their target files or folders, including targets that require a
resource key.

## Serve a file over HTTP

Choose **Serve over HTTP** beside a file to start a temporary local proxy. It
binds to `0.0.0.0` on an available port and supports HTTP byte-range requests
for media players and other clients. Copy the displayed `127.0.0.1` URL for
playback on this computer. For another device, replace `127.0.0.1` with this
computer's network address. Stop serving in the dialog or serve another file to
replace the current proxy. The proxy stops when the app closes.

Select one or more MP4 files using the playlist icon beside each file, then
choose **Create playlist** to serve an extended M3U8 playlist that points to
each proxied MP4. This does not transcode or segment the videos into HLS; use a
player that supports MP4 entries in M3U playlists.

If a file's size is unknown, the app asks before starting. Agreeing means the
proxy downloads the entire file into memory on its first request and keeps it
cached until the proxy stops, so byte-range requests can be served correctly.

The endpoint has no authentication. Anyone who can reach the computer and port
can access the file while it is being served, so only use it on a trusted
network.

## Credential storage

AWS credentials and Google session tokens are stored using the platform's
secure storage and are not included in the application source. On Linux this
uses the Secret Service keyring through libsecret. Do not use long-lived AWS
keys with broad permissions; prefer a dedicated, least-privilege IAM identity.
