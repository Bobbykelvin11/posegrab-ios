# PoseGrab

Free iOS app that finds clear selfies of a person in a video. Unsigned IPA for sideloading (Sideloadly, AltStore, SideStore). Everything runs on the iPhone (Vision, AVFoundation, Core Image); nothing is uploaded.

## What it does
- **Pick Video** (Photos or Files, several at a time) or share a video to **Grab poses**.
- Scans frames (5 per second by default) and scores every face: Vision face capture quality, sharpness (Laplacian variance of the face crop), face size, eyes open (landmarks) and exposure. Blurry, tiny, cut-off and eyes-closed faces are rejected.
- **Pose variety:** yaw, pitch and roll are binned (front, left/right three-quarter, profile, up, down, tilt). The best frame per bin is picked, then more are added in rotation, skipping near-duplicates (feature-print distance) and frames closer than 0.5 s.
- **Choose person:** faces are grouped (tracking plus face feature print); the most frequent person is the default.
- **Selfie crop by default** (face and shoulders, 4:5, face centered like a phone selfie) with light enhancement on. Face-only square and full frame are options. JPEG or PNG at full resolution.
- **Numbered files:** `<VideoName>_001.jpg`, `_002`... in time order (or best first). Saved to a new Photos album "PoseGrab – <video name>" and to Files > On My iPhone > PoseGrab > <video name>. Share all or share a zip.

## Build
Push to `main`. GitHub Actions (macos-15) runs `swift test`, generates the project with XcodeGen, archives with `CODE_SIGNING_ALLOWED=NO`, and uploads the `PoseGrab-ipa` artifact.
