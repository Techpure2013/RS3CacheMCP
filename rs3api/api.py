"""
The client API surface, read out of the typings so it cannot drift, plus where the typings are
wrong.

The second half is the point. The typings are generated and incomplete: properties that exist on
the live client are missing, one documented property does not exist, and one is counted in units
nothing else uses. Each cost an afternoon of probing and none is discoverable by reading.

Where a gotcha contradicts the typings, the gotcha wins. It came off a running client.

Tools:
  rs3_api          the surface, by name or member
  rs3_api_gotchas  what has been proved wrong about it
"""

import io
import json
import os
import re

from rs3api.paths import TYPINGS

DECL = re.compile(r"^(\s*)(?:declare\s+)?(?:export\s+)?"
                  r"(class|interface|namespace|enum|type)\s+([A-Za-z_]\w*)")

MEMBER = re.compile(r"^\s*(?:readonly\s+|static\s+|const\s+|function\s+|let\s+|var\s+)*"
                    r"([A-Za-z_]\w*)\s*[?(:<]")


# each one is something a running client did
GOTCHAS = [
    {
        "subject": "ui.Component:Destroy() and its Subscribe callbacks",
        "claim": "Destroy does not release the component's callbacks, nor those of children destroyed "
                 "with it. They go when the plugin that subscribed them unloads, so callbacks a UI "
                 "library subscribed for you outlive your reload. Unsubscribe them first if they hold "
                 "anything big.",
        "evidence": "Measured in game: a Layer with an ONMOUSEOVER callback that alone held a weak-keyed "
                    "marker, then Destroy. The marker was still alive at every full collect for "
                    "minutes. The same with Unsubscribe(ui.Hook.ONMOUSEOVER) before Destroy: gone at "
                    "the first collect. 952-4: a child layer's callback survived its parent's "
                    "Destroy on every load; a plugin's own callback on a destroyed layer was freed "
                    "when that plugin reloaded (4 loads of 4). Callbacks prettyui subscribes for a "
                    "plugin's widgets last until prettyui unloads, so every prl quest-helper kept the "
                    "whole old copy (about 1 MB each) until prl prettyui freed them all.",
        "build": "952-4",
    },
    {
        "subject": "ui.Component:UnsubscribeAll(hook), ui.Component:Unsubscribe(hook)",
        "claim": "Both throw when there is nothing to remove: UnsubscribeAll or Unsubscribe without "
                 "a key, when the component has no hook of that kind, even if it has others. "
                 "Unsubscribe with a key never throws. Avoid the throwing forms: see the entry on "
                 "API calls that throw.",
        "evidence": "On a component with no hooks at all both throw \"Component doesn't have any "
                    "active hooks\" (952-4). UnsubscribeAll has also thrown \"Component doesn't have "
                    "any active hook of type ONBUTTONPRESSED\" (951-3), and keyless "
                    "Unsubscribe(ONMOUSEOVER) on a layer holding only ONCLICK threw \"... any active "
                    "hook of type ONMOUSEOVER\" (952-4). Keyed Unsubscribe of a key "
                    "never subscribed, and the same keyed Unsubscribe twice, did not throw (952-4). "
                    "A PluginShutdown that looped pcall(c.UnsubscribeAll, c, hook) over 13 hook kinds "
                    "across a window's components crashed the whole client on prl, pcall or not.",
        "build": "952-4",
    },
    {
        "subject": "an API call that throws, even inside pcall",
        "claim": "The calling plugin's old copy is never freed again: it survives prl, poff and a "
                 "reload of its dependencies, until the client restarts.",
        "evidence": "Measured in game on 952-4, each load registering its _ENV in a weak table: the loads "
                    "that made one pcall'd Unsubscribe(hook) or UnsubscribeAll(hook) that threw "
                    "(loads 1, 6, 11, 12) stayed alive through every later reload, 25 for load 1, "
                    "and through prl prettyui. Every load that made no throwing call was freed "
                    "(2-5, 7-10, 13-15). Why the client holds on is unknown.",
        "build": "952-4",
    },
    {
        "subject": "ui.Interfaces:GetComponent(...)",
        "claim": "Returns a new handle on every call. == compares equal, but rawequal is false and a "
                 "table keyed by one handle does not find another. The client holds no handles, so a "
                 "weak-keyed entry goes as soon as Lua drops its handle, live component or not.",
        "evidence": "952-4: the same component fetched twice, rawequal false, == true, table key "
                    "missed. A live layer and a destroyed one, each held only as a weak key, were "
                    "both gone after one full collect. prettyui 1.4.0 added "
                    "Components.sameComponent for this.",
        "build": "952-4",
    },
    {
        "subject": "an Event handler that throws",
        "claim": "The client logs it, drops that handler after its first error, and leaves the "
                 "plugin's other handlers running.",
        "evidence": "952-4: an Event.Logic handler that threw on its first 3 calls ran once in 6 s "
                    "and logged \"Event Logic callback error\" once; the same plugin's other Logic "
                    "and Draw handlers kept going. Its load was freed on reload like any other.",
        "build": "952-4",
    },
    {
        "subject": "time inside a plugin",
        "claim": "There is no os library, so no os.clock. Event.Draw's timeDeltaSecs is the clock: "
                 "work done in a draw handler lengthens the next frame's delta.",
        "evidence": "952-4: type(os) is nil in a plugin. A 12,000,000-step Lua loop in a draw "
                    "handler added 84-158 ms to the next timeDeltaSecs (51 ms in stock Lua 5.4 on the "
                    "same PC), so plugin Lua runs about 2-3x slower. Measured that way: "
                    "utils.CalcTextWidth about 0.05 us a character (under 0.3, unique strings), a "
                    "ui.Text created with font, content and size about 12 us, a Layer about 2 us, "
                    "Destroy under 1 us a component. Small costs hide in frame slack, so time "
                    "batches big enough to stand out.",
        "build": "952-4",
    },
    {
        "subject": "reloading a plugin whose old copies are kept",
        "claim": "Each kept old copy makes that plugin's prl slower. Other plugins reload as fast "
                 "as ever, and frame time during play does not change.",
        "evidence": "952-4, prl quest-helper while prettyui held its old copies: the stall grew from "
                    "0.2 s (2 copies) to about 1 s (11) and 2.5-2.9 s (17-19), and dropped back to "
                    "0.2 s once prl prettyui freed them. A small plugin's prl took 26 ms with 16 "
                    "Quest Helper copies kept and 34 ms with none. Quest Helper's and prettyui's Lua "
                    "per reload stayed 17-25 ms in the client model, and no single call hit the "
                    "1000 ms limit, so the growth is client-side.",
        "build": "952-4",
    },
    {
        "subject": "ui.Sprite.rotationRadians",
        "claim": "Any rotation other than 0 draws a faint dotted outline round the sprite's whole "
                 "box, whatever the image. Draw pre-rotated frames at rotation 0 instead.",
        "evidence": "Beta 951-3, Quest Helper's arrows: a plain solid square got the outline too; "
                    "the same image rotated beforehand and drawn at 0 did not. Another plugin saw a "
                    "similar line on an unrotated sprite whose size it never set (cause unconfirmed).",
        "build": "951-3",
    },
    {
        "subject": "prl / poff of a plugin others depend on",
        "claim": "Its dependents get their PluginShutdown run and stay off until turned on again.",
        "evidence": "prl prettyui ran Quest Helper's shutdown, and Quest Helper only loaded again on "
                    "prl quest-helper. Every load gets a fresh env over one shared _G, and the "
                    "debug library is nil inside a plugin.",
        "build": "951-3",
    },
    {
        "subject": "ui.Sprite:SetAssociatedObject(objectID, quantity)",
        "claim": "The quantity argument can't be passed from Lua; set associatedObjectQuantity "
                 "after a one-argument call instead.",
        "evidence": "SetAssociatedObject(id, 20) with a Lua integer failed live: \"sol: no matching "
                    "function call takes this number of arguments and the specified types\". The "
                    "docs type it Uint64 and Lua has no way to make one. SetAssociatedObject(id) "
                    "then sprite.associatedObjectQuantity = 100 worked: coins drew as a pile, not "
                    "the single coin a bare call gives. Quest_Helper requirement icons, 2026-11-07.",
        "build": "951-1",
    },
    {
        "subject": "NPCEntity.aabb, PlayerEntity.aabb",
        "claim": "Both exist and work, though neither is declared in game.d.ts.",
        "evidence": "Read back live on a wolf: aabb = { min = { 1463658, 4843, 1769085 }, "
                    "max = { 1464760, 5418, 1769347 } }. The math.d.ts header does mention them, "
                    "so the two files disagree with each other and math.d.ts is the right one.",
        "build": "949-1",
    },
    {
        "subject": "LocEntity.aabb",
        "claim": "Exists, despite both files saying it is the one entity without a bounding box.",
        "evidence": "A Tree returned 2706 x 4083 x 2877. The width and length fallback could not "
                    "have produced that: it builds X out of whole tiles and 2706 is not a "
                    "multiple of 512.",
        "build": "949-1",
    },
    {
        "subject": "NPCEntity.facing",
        "claim": "Counts a full turn in 512, not the 2048 that every other angle in this api uses.",
        "evidence": "Twelve exact fits of a cache model's outline against the live aabb. Pin the "
                    "multiplier at four and the leftover holds at 1403 give or take twelve. "
                    "Treating it as 2048ths turns a model at a quarter of the right rate, which "
                    "looks like an alignment that is nearly right and drifts as the thing turns.",
        "build": "949-1",
    },
    {
        "subject": "ui.Model.rotation",
        "claim": "Documented but absent. Not writable and not readable.",
        "evidence": "Write returned false and the read came back nothing, while screenOffset and "
                    "worldOffset, both Vector3 on the same object, took fine. There is no way to "
                    "pose a model in the client, and ModelGroup is not a way round it either: "
                    "AddCamera and activeCamera both return nothing.",
        "build": "949-1",
    },
    {
        "subject": "ui.Sprite.spriteID",
        "claim": "Stays -1 when a plugin's own art is bound. That is correct, not a failure.",
        "evidence": "spriteID is the stock sprite slot. runtimeSprite is the property that says "
                    "whether your own png actually bound, and the resource's own inUse flag is "
                    "the other half of the answer.",
        "build": "949-1",
    },
    {
        "subject": "ui.Sprite alpha and colour",
        "claim": "Sprite has none of its own. They are inherited from Component, and there is a "
                 "separate SpriteDataConfig besides.",
        "evidence": "Reading a class's own block in the typings gives half its surface. The base "
                    "class holds the rest, and these files do not repeat inherited members.",
        "build": "949-1",
    },
    {
        "subject": "Plugin png in a client owned interface",
        "claim": "Binds and reports healthy, and never draws.",
        "evidence": "A Layer plus Sprite parented into the backpack, interface 1473: write true, "
                    "runtimeSprite a live object, resource inUse true, hidden false, visible true, "
                    "sized to the slot and positioned on it. Nothing appears. A stock sprite id in "
                    "the very same component draws immediately. job-gauges does the identical "
                    "assignment and its sprites do draw, but into its own overlay rather than into "
                    "an interface the client owns.",
        "build": "949-1",
    },
    {
        "subject": "Writing any property through sol",
        "claim": "pcall returning true does not mean the value was kept.",
        "evidence": "sol accepts a property assignment it cannot convert and silently drops it, so "
                    "the write raises nothing and changes nothing. The only trustworthy test is to "
                    "read the value back.",
        "build": "949-1",
    },
    {
        "subject": "nil reaching a native argument",
        "claim": "Takes the client down. It is not a lua error and pcall cannot catch it.",
        "evidence": "Vector3.new(x, nil, z) from an entity that went out of range mid frame. "
                    "Check the type before the call, not around it.",
        "build": "949-1",
    },
    {
        "subject": "pairs(id.VarPlayer), pairs(id.Interface) and the other id tables",
        "claim": "Yield id, name: the key is the number and the value is the name. Indexing goes the "
                 "other way, id.VarPlayer[name] is the id, so a loop written as `for name, vid in "
                 "pairs(...)` gets strings where it wants numbers.",
        "evidence": "Made twice. necro-probe's first interface snapshot threw the name away and "
                    "printed bare numbers; quest-dev's worldscan compared a name with 0 and died "
                    "with \"attempt to compare number with string\". Varbit ids come back negative, "
                    "base vars positive, and some var types throw on read, so guard the read.",
        "build": "949-1",
    },
    {
        "subject": "Entity handles kept between frames",
        "claim": "Dangle. The client frees them and isValid cannot save you.",
        "evidence": "An NPCEntity taken from a MiniMenu entry and read on a later frame crashes "
                    "once the npc despawns, because reading isValid is itself the read that "
                    "faults. Store an identity -- a uid, or a tile and level -- and look the "
                    "entity up again from the lists each frame.",
        "build": "949-1",
    },
    {
        "subject": "HTTPRequest.new",
        "claim": "The first argument is a url object from Plugin.urls, not a string, whatever the "
                 "typings say. They declare it as baseURL: string.",
        "evidence": "Passing a string returns \"stack index 1, expected userdata, received string\" "
                    "out of the shared_ptr constructor, naming LuaPluginMetadata::URL. The url has "
                    "to be declared in plugin.json under a urls block and reached as "
                    "Plugin.urls.<name>, and a manifest change needs plugins_refresh. It does not "
                    "go the other way either: concatenating one raises \"attempt to concatenate a "
                    "sol.jag::scripting::LuaPluginMetadata::URL value\", so it cannot be logged by "
                    "building a string out of it. Pass it to HTTPRequest and say the route "
                    "separately.",
        "build": "949-1",
    },
    {
        "subject": "config.Quest",
        "claim": "Enumerates with pairs and gives 533 quest configs, which is more than the cache "
                 "has decoded and far more than quest_vars records.",
        "evidence": "The cache holds 531 Quest rows with an empty data column for every one, so "
                    "titles are only reachable from a running client. QuestType there carries "
                    "name, sortName, difficulty, questPoints, masterQuestVars with their start and "
                    "end states, preReqQuests, preReqSkills and startCoordGrids.",
        "build": "949-1",
    },
    {
        "subject": "Event.Logic",
        "claim": "Carries logicTick, not tick.",
        "evidence": "EventChannel<{ logicTick: number }>. Subscribing and reading e.tick gets nil "
                    "forever, with no error.",
        "build": "949-1",
    },
    {
        "subject": "NPCList.ByConfigID, ByConfig, Filter by config",
        "claim": "All return nothing.",
        "evidence": "Every config keyed lookup comes back empty, so matching has to fall back to "
                    "the display name.",
        "build": "949-1",
    },
    {
        "subject": "Component category and dynamic ids",
        "claim": "Hard limited to 0 to 256.",
        "evidence": "Going past it fails to create. Use a distinct category per panel rather than "
                    "one category with many ids.",
        "build": "949-1",
    },
    {
        "subject": "A focused InputField",
        "claim": "Eats every key, Escape included.",
        "evidence": "There is no key left to close a window with while a text box has focus, so "
                    "give it a button.",
        "build": "949-1",
    },
    {
        "subject": "An empty inventory slot",
        "claim": "Its obj is not nil: an ObjType with id -1, and count 0. Test count == 0 or "
                 "obj.id == -1, never obj == nil.",
        "evidence": "Measured in game: backpack GetSlots gave 28 userdata slots; the empty one had obj "
                    "userdata, obj.id -1, count 0.",
        "build": "952-4",
    },
    {
        "subject": "Inventory.Find on an inventory the client does not hold",
        "claim": "Returns an Inv, never nil, and never throws: isValid false, slotCount 0, "
                 "GetSlots nil. Check isValid, not nil.",
        "evidence": "Measured in game: Find on every id 0..4096 returned non-nil, 9 valid, 0 threw; a full "
                    "scan cost 0.6 to 2.7 ms. Inv 4000: isValid false, slotCount 0, GetSlots nil.",
        "build": "952-4",
    },
    {
        "subject": "PersistentDB:Get",
        "claim": "Returns a copy: editing it changes nothing stored until you Set it again. Number "
                 "keys come back as numbers, string keys as strings.",
        "evidence": "Measured in game: Set {a=1}, edit the Get result to a=2, Get again: a=1, not the same "
                    "table. {[1],[2],[\"3\"]} came back 1:number 2:number 3:string.",
        "build": "952-4",
    },
    {
        "subject": "Event payloads",
        "claim": "Are userdata, not tables: read fields by name, pairs() over one fails. "
                 "VarTransmit's oldValue and newValue are numbers.",
        "evidence": "Measured in game: NPCEntityAdded payload userdata (npcEntity userdata), VarTransmit "
                    "payload userdata (var userdata, oldValue/newValue number).",
        "build": "952-4",
    },
    {
        "subject": "PluginPermissions values",
        "claim": "Are userdata (sol PluginPermission), not integers. Plugin.HasPermission is false "
                 "for one the manifest does not list.",
        "evidence": "Measured in game: httpAccess, chatAccess and trackingAccess print as "
                    "sol.jag::scripting::PluginPermission; HasPermission false for all three with "
                    "none requested. Plugin.urls is a table.",
        "build": "952-4",
    },
    {
        "subject": "A destroyed component, and what a plugin leaves at unload",
        "claim": "Reading a destroyed component's properties does not throw. Components a plugin "
                 "made and never destroyed are removed by the client when it unloads, so a reload "
                 "does not stack them.",
        "evidence": "Measured in game: hidden read false after Destroy, no throw. Leftover test: a label "
                    "made at load with no PluginShutdown; after prl, 0 labels from earlier loads, "
                    "twice.",
        "build": "952-4",
    },
    {
        "subject": "ObjType trade flags and buy limit",
        "claim": "isStockmarket is the cache's opcode 65; isTradeable is false exactly when opcode "
                 "15 is set (coins are tradeable without 65). stockmarketBuyLimit is 100 when the "
                 "cache sets none. config.X.FromID and config.X.NAME give nil for an unknown id or "
                 "name, no throw. varBitMask is in place, not shifted.",
        "evidence": "Measured in game, nine items: coins true/false limit 100; lobster true/true 10000; "
                    "bronze sword true/true 100; whip true/true 10; Ectophial, Cape of legends, Max "
                    "cape, Bonecrusher and legacy Rune platebody 1127 (cost 1) false/false, each "
                    "with opcode 15 in the cache and the tradeable four without. T4: Obj 9999999, "
                    "NPC -5, unknown name all nil. T5: TOPLEVEL_V2_ACTIVE_SKINSET mask 4064 (bits "
                    "5-11).",
        "build": "952-4",
    },
    {
        "subject": "require",
        "claim": "The client runs its own require. A module that returns a string comes back nil, "
                 "so return a table. Each prl runs the plugin's modules again; nothing is cached "
                 "across reloads.",
        "evidence": "Measured in game: require(\"probe/block\") returning a string gave nil (\"attempt to "
                    "index a nil value (upvalue 'BLOCK')\") on six loads. A 231 KB filler module "
                    "reported ran this load true on every prl.",
        "build": "952-4",
    },
    {
        "subject": "The plugin sandbox",
        "claim": "Lua 5.4. Missing: os, io, debug, package, utf8, dofile, loadfile, loadstring. "
                 "Present: load, string.dump, string.pack, table.move, math.type, coroutine. _G is "
                 "not _ENV; the env has a metatable and holds Plugin, __PACKAGES_LOADED, "
                 "__PACKAGES_LOADING and __THIS_PLUGIN. The collector runs, incremental, and the "
                 "heap is about 1.8 MB before a plugin's first line.",
        "evidence": "Measured in game, sandbox, globals and collector lines, nine loads, 12-10.",
        "build": "952-4",
    },
    {
        "subject": "The 1000 ms limit",
        "claim": "Wall time per call. Past it the running Lua gets an error, so a pcall around the "
                 "work catches it and the plugin keeps running.",
        "evidence": "Measured in game, limit step: a 1500 ms spin inside pcall cut at 1005 ms; pcall false, "
                    "\"Maximum function execution time of 1000 ms exceeded in Lua (method unknown, "
                    "line 273)\"; later steps ran.",
        "build": "952-4",
    },
    {
        "subject": "Client object types",
        "claim": "Objects are userdata with a metatable: config rows, var entries, components, "
                 "Vector4, the interface manager. tostring names them, e.g. config.Obj.COINS(995). "
                 "Event, id.*, config.* and Inventory themselves are plain tables.",
        "evidence": "Measured in game, objects line, 12-10.",
        "build": "952-4",
    },
    {
        "subject": "What things cost in game",
        "claim": "Client in front: plugin Lua runs about 1.6x slower than stock lua54 on the same "
                 "PC (2.5x with the client in the background). Compiling with load(): about 49 KB "
                 "a ms; require of the same size took about twice as long. A ui.Text with size, "
                 "pos, font and content: about 6 us. utils.CalcTextWidth: about 0.11 us plus "
                 "0.003 us a character. An event handler call: about 0.5 us. Allocation: about "
                 "2.8 us a KB with its collection, on top of the Lua. Drawing 1000 live texts: no "
                 "measurable frame cost. Event.Logic fires every 20 ms whatever the frame rate; "
                 "ServerLogic every 600 ms.",
        "evidence": "Measured in game, seven runs 12-10 on a Ryzen 9 7950X, each step timed by the "
                    "next frame against recent frames; medians across runs. Single-frame steps "
                    "under about 5 ms sit inside frame noise.",
        "build": "952-4",
    },
    {
        "subject": "Plugins share one Lua heap",
        "claim": "collectgarbage(\"count\") reports every plugin's memory, not just yours, and "
                 "collectgarbage(\"collect\") walks all of it: about 1.5 ms a MB, so 8 ms once "
                 "Quest Helper is on. A plugin that forces full collects pays for everyone's heap.",
        "evidence": "A test plugin's heap at chunk start went from 1885 KB to 4370 KB after pon "
                    "quest-helper and stayed there across three of its reloads. Its full collect "
                    "took a median 2.8 ms at 2.6 MB and 8 ms at 5.5 MB.",
        "build": "952-4",
    },
    {
        "subject": "The log line prefix",
        "claim": "The client prints each log() as Plugin Name(N), where N is the source line of "
                 "the log call. That shows where a message came from without adding it yourself.",
        "evidence": "Quest Helper(30) for "
                    "main.lua:30 and Quest Helper(250) for src/ui/main.lua:250.",
        "build": "952-4",
    },
    {
        "subject": "Coins in the inventory",
        "claim": "Are not in INV. They live in MONEY_POUCH.",
        "evidence": "Counting coins by walking the backpack finds none.",
        "build": "949-1",
    },
    {
        "subject": "Lua truthiness",
        "claim": "0 is truthy, and so is the empty string.",
        "evidence": "`hull.rest or DEFAULT` takes a stored 0 rather than the default, so a field "
                    "meaning \"not measured\" has to be absent, not zero. Only nil and false are "
                    "falsy in lua.",
        "build": "any",
    },
]


def _files():
    out = []
    for root, _dirs, names in os.walk(TYPINGS):
        for n in names:
            if n.endswith(".d.ts"):
                out.append(os.path.join(root, n))
    return sorted(out)


_CACHE = {"decls": None}


def _parse(path):
    """Every class, interface, namespace and enum in one file, with its body kept verbatim.

    Brace depth, not a parser. These files are hand written and regular, and keeping the body
    verbatim means what comes back is what is in the file.
    """
    text = io.open(path, encoding="utf-8", errors="replace").read().split("\n")
    out, stack, depth = [], [], 0

    for i, line in enumerate(text):
        m = DECL.match(line)
        opens = line.count("{") - line.count("}")
        if m and "{" in line:
            stack.append({"kind": m.group(2), "name": m.group(3), "start": i, "depth": depth,
                          "ns": [s["name"] for s in stack if s["kind"] == "namespace"]})
        depth += opens
        while stack and depth <= stack[-1]["depth"]:
            d = stack.pop()
            body = text[d["start"]:i + 1]
            qual = ".".join(d["ns"] + [d["name"]]) if d["ns"] else d["name"]
            members = []
            for b in body[1:-1]:
                mm = MEMBER.match(b)
                if mm and not DECL.match(b):
                    members.append(mm.group(1))
            out.append({
                "name": d["name"], "qualified": qual, "kind": d["kind"],
                "file": os.path.basename(path), "path": path.replace("\\", "/"),
                "line": d["start"] + 1,
                "extends": (re.search(r"extends\s+([A-Za-z_][\w.]*)", body[0]) or [None, None])[1]
                if "extends" in body[0] else None,
                "members": members,
                "text": "\n".join(body),
            })
    return out


def model():
    """The Lua typings generated from the public docs (docstypes.py) with the extras files'
    members merged in, or None before the first fetch."""
    from rs3api import docstypes
    try:
        m = json.load(io.open(docstypes.MODEL, encoding="utf-8"))
    except (OSError, ValueError):
        return None
    for q, add in docstypes.extras().items():
        t = m["types"].setdefault(q, {"kind": "class", "extends": None, "file": "extras", "line": 0,
                                      "text": "", "members": {}})
        t["members"].update(add["members"])
        t["extends"] = add["extends"] or t["extends"]
    return m


def stamp():
    """Each typings file with its change time, so a long-running server sees an edit: the
    generated model and the extras when there is one, else the hand-written .d.ts files."""
    from rs3api import docstypes
    if os.path.isfile(docstypes.MODEL):
        return tuple((f, os.stat(f).st_mtime_ns) for f in [docstypes.MODEL] + docstypes.extras_files())
    return tuple((f, os.stat(f).st_mtime_ns) for f in _files())


def _from_model(m):
    from rs3api import docstypes
    return [{"name": q.rsplit(".", 1)[-1], "qualified": q, "kind": t["kind"], "file": t["file"],
             "path": os.path.join(docstypes.OUT, t["file"]).replace("\\", "/"), "line": t["line"],
             "extends": t["extends"], "members": sorted(t["members"]), "text": t["text"]}
            for q, t in m["types"].items()]


def _all():
    now = stamp()
    if _CACHE["decls"] is None or _CACHE.get("stamp") != now:
        m = model()
        if m is not None:
            decls = _from_model(m)
        else:
            decls = []
            for f, _ in now:
                decls.extend(_parse(f))
        _CACHE["decls"] = decls
        _CACHE["stamp"] = now
    return _CACHE["decls"]


def _gotchas_for(names):
    low = [n.lower() for n in names]
    hits = []
    for g in GOTCHAS:
        s = g["subject"].lower()
        if any(n in s for n in low if len(n) > 2):
            hits.append(g)
    return hits


def tool_api(args):
    name = (args.get("name") or "").strip()
    member = (args.get("member") or "").strip()
    kind = (args.get("kind") or "").strip().lower()
    full = bool(args.get("full"))
    if not name and not member:
        raise ValueError("give a name, or a member to search for")

    decls = _all()
    if not decls:
        return {"found": 0, "note": "no plugin api typings at %s. They come with the RS3 plugin project: "
                                    "set RS3MCP_PROJECT to the folder holding shared/types" % TYPINGS}
    if kind:
        decls = [d for d in decls if d["kind"] == kind]

    if member:
        low = member.lower()
        hit = [d for d in decls if any(m.lower() == low for m in d["members"])]
        if name:
            hit = [d for d in hit if name.lower() in d["qualified"].lower()]
    else:
        low = name.lower()
        exact = [d for d in decls if d["name"].lower() == low or d["qualified"].lower() == low]
        hit = exact or [d for d in decls if low in d["qualified"].lower()]

    # an exact hit comes back whole
    whole = full or len(hit) <= 3
    out = []
    for d in hit[:60]:
        # the full path, so a claim resolves elsewhere
        rec = {"qualified": d["qualified"], "kind": d["kind"],
               "file": d["file"], "path": d["path"], "line": d["line"],
               "extends": d["extends"], "members": d["members"]}
        if whole:
            rec["declaration"] = d["text"]
        out.append(rec)

    names = [d["qualified"] for d in hit[:60]] + ([name] if name else []) + \
            ([member] if member else [])
    return {"found": len(hit), "showing": len(out), "results": out,
            "gotchas": _gotchas_for(names),
            "note": "declarations omitted, too many matches; narrow it or pass full=true"
            if not whole else None}


def tool_gotchas(args):
    subject = (args.get("subject") or "").strip().lower()
    got = GOTCHAS
    if subject:
        got = [g for g in GOTCHAS
               if subject in g["subject"].lower() or subject in g["claim"].lower()
               or subject in g["evidence"].lower()]
    elif not args.get("all"):
        # bare, the claims alone fit
        return {"gotchas": [{"subject": g["subject"], "claim": g["claim"]} for g in GOTCHAS],
                "note": "Claims only. subject= gives the evidence for a match, all=true for every one."}
    return {"gotchas": got,
            "note": "Every one of these was observed on a running client. Where one contradicts "
                    "the typings, the observation is the one to believe."}


TOOLS = [
    {"name": "rs3_api", "fn": tool_api,
     "description": "Find a class, interface, namespace or enum in the RS client API typings, or "
                    "find everything that has a given member. Returns the declaration verbatim "
                    "plus anything known to be wrong about it. Use member= to answer questions "
                    "like which entities expose aabb.",
     "inputSchema": {"type": "object", "properties": {
         "name": {"type": "string", "description": "type name, qualified or not, e.g. Sprite or ui.Sprite"},
         "member": {"type": "string", "description": "a property or method name to search for across all types"},
         "kind": {"type": "string", "description": "narrow to class, interface, namespace or enum"},
         "full": {"type": "boolean", "description": "return full declarations even for a wide search"}}}},
    {"name": "rs3_api_gotchas", "fn": tool_gotchas,
     "description": "Everything known to be wrong or surprising about the RS client API: "
                    "properties that exist but are not declared, one that is documented and does "
                    "not exist, units that differ from the rest of the api, and the crash shapes. "
                    "Each with what was actually observed. Worth reading before trusting a typing.",
     "inputSchema": {"type": "object", "properties": {
         "subject": {"type": "string", "description": "filter, e.g. aabb, sprite, facing, crash"},
         "all": {"type": "boolean", "description": "every entry with its evidence"}}}},
]
