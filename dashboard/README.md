# Transcendence dashboard

Flutter (Riverpod, no `setState`) front end for the `transcendence` program. It reads the local API
(`transcendence serve`) with a bearer token and keeps a Hive mirror, so the last data still shows when the core is stopped.

    flutter pub get
    flutter test                 # needs ../crates/core: cargo build --release
    flutter analyze
    flutter run -d macos         # or: flutter build web --no-web-resources-cdn

See the repository `README.md` for what the program does and `SPEC.md` for the design.
