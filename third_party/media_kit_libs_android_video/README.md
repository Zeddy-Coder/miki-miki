> **Miki Miki:** a copy of media_kit_libs_android_video 1.3.8 (MIT, see LICENSE) used through `dependency_overrides`.
> The only change is in `android/build.gradle`: libmpv comes from the app's own build
> (`.github/workflows/libmpv-android.yml`, release `libmpv-android-v1.1.7-mpdecimate-2`) — media-kit's libmpv v1.1.7 with
> FFmpeg's `mpdecimate` filter (FFmpeg configured with `--enable-gpl`; the app is GPL-3.0), so Anime4K can drop
> repeated frames before its shaders; plus two FFmpeg patches (`.github/libmpv/`): a stalled MediaCodec decoder no
> longer hangs the player, and mpdecimate's 8x8 sum of differences runs in NEON.

# [package:media_kit_libs_android_video](https://github.com/media-kit/media-kit)

[![](https://img.shields.io/discord/1079685977523617792?color=33cd57&label=Discord&logo=discord&logoColor=discord)](https://discord.gg/h7qf2R9n57) [![Github Actions](https://github.com/media-kit/media-kit/actions/workflows/ci.yml/badge.svg)](https://github.com/media-kit/media-kit/actions/workflows/ci.yml)

Android package providing video (& audio) native libraries for [`package:media_kit`](https://github.com/media-kit/media-kit).

## License

Copyright © 2021 & onwards, Hitesh Kumar Saini <<saini123hitesh@gmail.com>>

This project & the work under this repository is governed by MIT license that can be found in the [LICENSE](./LICENSE) file.
