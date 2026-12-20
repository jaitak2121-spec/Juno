# Jeevan Desktop Control

This component is based on [Freefall](https://github.com/walidboulanouar/freefall) at [commit 67d3757](https://github.com/walidboulanouar/freefall/commit/67d375713405aab12cea4bc5eadab121d822af71). The [MIT license and upstream copyright](LICENSE) accompany the source and the Mac bundle.

On macOS 14 or later, run these commands from the Jeevan repository:

```sh
cd desktop/mac/desktop-control
./scripts/install.sh --debug
open "app/build/Jeevan Desktop Control.app"
```

Move the finished app to Applications to open it from the **Desktop voice control** button in Jeevan Desk. The fork retains the upstream bundle identifier so an existing installation can keep its preferences. Keep one copy in Applications. macOS may ask for permissions again depending on how the new build is signed.

Jeevan Desk manages your planner, notes and Android task queue. Desktop Control provides push-to-talk Mac actions and has its own model setup.
