# Sample Engine Android APK Builder

Minimal, zero-dependency Android WebView wrapper built entirely on **GitHub Actions** (no local JDK, Android SDK, or Gradle required).

## How it works

1. In Sample Engine (**Settings → Game Settings → EXPORT → Android APK**), the editor packages `meta.json`, `game.html`, optional `game.wasm`, and optional `icon.png` into a ZIP.
2. The browser sends that ZIP to `POST /api/apk` (Cloudflare Pages Function in `functions/api/apk.js`).
3. `/api/apk` attaches `input.zip` to a draft GitHub Release and dispatches `.github/workflows/build-apk.yml`.
4. GitHub Actions compiles and signs the APK using the preinstalled Android SDK (`aapt2`, `javac`, `d8`, `zipalign`, `apksigner`), attaches the `.apk` to the draft release, and removes `input.zip`.
5. The editor polls `GET /api/apk?id=<buildId>` and downloads the `.apk` automatically when ready.

Draft releases older than 24 hours are pruned automatically.

## Setup

1. Push the contents of `android-oss/` to a GitHub repository (e.g. `sample-engine-apk`, public or private).
2. Create a fine-grained GitHub Personal Access Token scoped to that repository with:
   - **Actions**: Read and write
   - **Contents**: Read and write
3. Configure environment variables on your Sample Engine Cloudflare Pages project:
   - `GITHUB_TOKEN`: the token above (Secret)
   - `GITHUB_REPO`: `owner/sample-engine-apk`
   - Optional: `GITHUB_BRANCH` (default: `main`)
   - Optional: `APK_WORKFLOW` (default: `build-apk.yml`)
4. Deploy Sample Engine to Cloudflare Pages.

## Optional release signing

Without keystore secrets, APKs are signed with a freshly generated debug keystore (installable on Android devices for testing).

For consistent updates / Play Store distribution, add these secrets in GitHub (**Settings → Secrets and variables → Actions**):

- `ANDROID_KEYSTORE_B64`: base64-encoded `.jks` / `.p12` keystore
- `ANDROID_KEYSTORE_PASSWORD`
- `ANDROID_KEY_ALIAS`
- `ANDROID_KEY_PASSWORD` (optional, defaults to `ANDROID_KEYSTORE_PASSWORD`)

## License

MIT — see [LICENSE](LICENSE).
