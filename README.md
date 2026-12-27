# bloodcirculation

A tiling window manager for macOS written in Blood. Organize windows across displays and switch workspaces with **⌥1** through **⌥0**.

## Try it

On Apple silicon, install the Xcode Command Line Tools, Blood 0.0.22 and Python 3.11 or later. The playground uses sample windows.

```sh
make -j2
build/bloodcirculation --playground general
```

## Install

Run `make install`. Stop any other window manager, open `~/Applications/bloodcirculation.app` and grant Accessibility access in System Settings → Privacy & Security.

If you use Spaceman, run `./scripts/switch-wm blood` after installation to import your settings and switch for this session. Run `./scripts/switch-wm spaceman` to switch back.
