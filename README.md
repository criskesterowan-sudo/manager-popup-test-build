# manager-popup-test-build
ODU Matchday Live manager-popup test build and source

## Download

Download [`manager-popup-runtime-fix.zip`](manager-popup-runtime-fix.zip) for the updated 64-bit renderer and installation notes. This test build does not depend on the separate MinGW thread runtime DLL.

Close the game and Sider and back up the current `goalrush_dx.dll`, then copy the DLL from the ZIP into Sider's `content/goalrush` folder. Keep the existing Lua scripts, configuration, artwork, and other DLLs unchanged.

This is an in-game test build; Windows loading and in-game behavior have not been verified. The older `manager-popup-test-build.zip` remains available with the renderer source and the original test DLL.
