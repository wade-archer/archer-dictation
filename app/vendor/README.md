`LuaSkin.framework` is Lua 5.4.7 and its bridge to Objective-C, straight out of [Hammerspoon](https://github.com/Hammerspoon/hammerspoon) 1.1.1
(MIT, see [the licence](../licenses)). Nothing in it has been changed, and you can check that, because it still carries the signature of
Hammerspoon's maker: `codesign --verify --verbose app/vendor/LuaSkin.framework`, and `codesign -dvv` says whose it is. `build.sh` leaves out
what only a programmer needs and the part for Intel Macs, and signs it again together with the app.
