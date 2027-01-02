# ADR-0009: Fixed Signature of the Android APK

- **Status:** Accepted (by the maintainer on 2027-01-02, after trial 18)
- **Date:** 2027-01-02
- **Amends:** [ADR-0005](ADR-0005-native-android-app-capacitor.md) (signing key, left undecided there)

## Context

Android installs an update only if it is signed with the same key as the installed app. The workflow signed each APK with a debug key that may be new on every run, so an update could be refused and the person had to uninstall. The maintainer asked for a fixed key that is kept only in GitHub Actions secrets and never in the repository, logs, or artifacts; that the maintainer creates without seeing it; with a backup outside the repository; and without breaking the build when the secrets are missing.

## Decision

1. **The maintainer creates the key** with `scripts/new-android-signing-key.ps1`, in Windows PowerShell 5.1. It uses .NET and the GitHub CLI, both already installed; no Java or Android SDK is needed. RSA 4096, 10,000 days, subject `CN=BioGrid`, in a PKCS#12 file with a random password. No AI agent runs the script or reads what it creates.
2. **It is stored in two places:** the secrets `ANDROID_KEYSTORE_BASE64` and `ANDROID_KEYSTORE_PASSWORD`, and the folder `%USERPROFILE%\biogrid-signing-key`, which only that Windows user can open. The script never replaces a key, here or in GitHub.
3. **The workflow signs after Gradle, with `apksigner`.** Gradle and npm packages are not given the key: only the signing step receives the secrets, and it deletes the temporary file.
4. **A separate step compares the APK's certificate** with the public fingerprint in the Actions variable `ANDROID_SIGNING_CERT_SHA256`, and fails if they differ.
5. **Without both secrets the build still passes**, with a warning, and the artifact is called `biogrid-test-apk-temporary-signature` so that nobody installs it by mistake. With only one of them it fails.

## Alternatives Considered

- **A Gradle signing configuration:** it would give the key to the build and all its plugins.
- **`keytool`:** the usual tool, but it would mean installing Java.
- **A password typed by the maintainer:** easier to mistype, forget, or make weak.
- **Keeping the key only in GitHub:** GitHub does not show a secret again, so there would be no backup.

## Consequences

- Phones with an earlier APK must uninstall it **once**. After that, updates install over the app.
- Losing the key, or leaking it, means that everyone must uninstall (`docs/DEPLOY.md`, section 10).
- The backup folder holds the password next to the key: whoever copies the folder can sign as BioGrid. It was chosen so that the backup works on another computer.
- Anyone who can push a branch to the repository can write a workflow that uses the secrets. Today that is only the maintainer.
- The key is used in the same job that runs the npm packages and Gradle. They are not given it, but a malicious one could tamper with that machine. A separate job would reduce this risk.
- The APK is still a **debug build**, now with a fixed signature. Whether recyclers get a release build is not decided.
