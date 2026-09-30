#!/bin/bash

# Native Wayland clients use KWin/Maliit. Login shells must not restore IBus
# after Plasma has selected the Wayland input context.
if [ "${XDG_SESSION_TYPE:-}" != wayland ]; then
    export GTK_IM_MODULE=ibus
    export XMODIFIERS=@im=ibus
    export QT_IM_MODULE=ibus

    if type ibus-daemon >/dev/null 2>&1; then
        ibus-daemon -drx
    fi
fi
