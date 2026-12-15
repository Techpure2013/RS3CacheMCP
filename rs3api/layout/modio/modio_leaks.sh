#!/bin/sh
# leak run: the control, then every mod.io plugin, 6 reloads 2s apart, 4 at a time
# each run is its own simulated player, so netd logs them apart
M=C:/Users/Techp/Downloads/modio-plugins
OUT=$M/leaks
mkdir -p "$OUT"
export RS3_DEV_PLUGINS=$M/byid
# a GET is shared across players for 5 minutes, the wiki's own price interval
export RS3_NET_SHARE_S=300
cd C:/Users/Techp/Desktop/rs3cache/rs3api/layout || exit 1
# a plugin that does nothing: every number it shows is the sim's own
RS3_SIM_PLAYER=control timeout 1800 C:/Users/Techp/lua54/lua54.exe plugin_sim.lua modio/control/empty-menus/ 6 2 > "$OUT/_control.txt" 2>&1
echo "_control exit $?"
python -I -c "import json,sys; [print(r[0], r[1]) for r in json.load(open(sys.argv[1]))]" "$M/manifest.json" |
    tr -d '\r' |
    xargs -P 4 -n 2 sh -c '
        start=$(date +%s)
        RS3_SIM_PLAYER="sim-$1" timeout 1800 C:/Users/Techp/lua54/lua54.exe plugin_sim.lua "$RS3_DEV_PLUGINS/$0" 6 2 > "'"$OUT"'/$1.txt" 2>&1
        echo "$1 exit $? $(( $(date +%s) - start ))s"
    '
