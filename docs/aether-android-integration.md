# Aether Android core integration notes

## Current implementation boundary

PlusVpn2 now has an Android process owner for Aether and an ABI build script. The owner deliberately does not start a second Android VPN/TUN service: the existing Android VPN service remains the only system VPN service.

Aether's upstream CLI currently exposes a local SOCKS5 proxy and protocol/scanning flags. A usable end-to-end feature still needs an explicit profile/config model, service start/stop wiring, a protected/direct network strategy that avoids routing Aether's own transport back into its tunnel, listener readiness and failure reporting, plus packaged companion binaries/configuration for features such as Tor/Psiphon. Do not expose a user-facing “Aether connected” state until those pieces and device-level connectivity tests are in place.

## Build the Android executable

Initialize the upstream source submodule and install Rust/Cargo plus Android NDK:

```bash
git submodule update --init --recursive aether
cd android
ANDROID_NDK_HOME=/path/to/android-ndk bash compile-aether.sh
```

By default the script builds armeabi-v7a, arm64-v8a and x86_64. To build only one ABI (as CI does):

```bash
AETHER_ABIS=arm64-v8a ANDROID_NDK_HOME=/path/to/android-ndk bash compile-aether.sh
```

The executable is staged as android/app/src/main/jniLibs/<abi>/libaether.so so Android packages it in the app's native library directory. The script uses API 29 NDK clang, enables 16 KB max/common ELF page sizes, and rejects an unexpected dynamic dependency on libc++_shared.so.

## License review

The upstream Aether repository declares **GNU AGPLv3**. PlusVpn2's repository declares **GNU GPLv3**. Before distributing an APK that bundles the Aether executable, verify the combined distribution's license notices and source-code offer/compliance obligations; include the corresponding Aether source and license in the release materials. The submodule pins the source in the app repository history, but that alone is not a user-facing compliance notice or source offer.
