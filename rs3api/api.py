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
        "subject": "ui.RadioGroup:SetEntries(), and an empty radio group",
        "claim": "SetEntries is in the typings and docs but absent: calling it errors with attempt to call a nil "
                 "value. Fill a radio group with Add. A radio group drawn with no options is a suspected client "
                 "crash (integer divide by zero).",
        "evidence": "api-check run 8 (952-4, 12-17): r:SetEntries({a = 1, b = 2}) on a new RadioGroup raised "
                    "\"attempt to call a nil value (method 'SetEntries')\". Run 7: a RadioGroup made with only "
                    "SetSize, drawn for two frames before SetEntries was reached, killed the client with code "
                    "c0000094; a group filled by Add with 10 options drew fine.",
        "build": "952-4",
    },
    {
        "subject": "ONSELECTIONCHANGED from SetEntrySelected(id, true, true)",
        "claim": "The event comes on a later frame, not inside the call, and each handler ran twice for one "
                 "SetEntrySelected. One id subscribed twice keeps the last; two ids run in the order "
                 "subscribed; a handler returning false stops the ones after it; Subscribe with no id "
                 "replaces the earlier no-id one. ComboField:Select(id) as made fires nothing and returns nil.",
        "evidence": "api-check run 8 (952-4, 12-17) on a ui.List of 3: heard nothing during the call, then "
                    "a a (one handler), b b (id x twice, a then b), a b a b (ids a, b), a a (a returns false), "
                    "b b (no id twice). SetEntrySelected(2, true, false) fired nothing.",
        "build": "952-4",
    },
    {
        "subject": "ui.List and ui.ComboField entries",
        "claim": "List:Add takes a repeated id (two entries); ComboField:Add refuses it (false). SetEntries "
                 "with plain labels numbers ids from 0. List.entries is a new table of new entry objects "
                 "each read. maxSelected is 1 as made. Removing a combo's selected entry moves the "
                 "selection to another entry; Clear sets selectedID -1. A carousel selects its first "
                 "Add and reads selectedID 0 after Clear.",
        "evidence": "api-check run 8 (952-4, 12-17): Add(\"a\", 1), Add(\"b\", 1) gave true, true and 2 "
                    "entries on a List, true, false on a ComboField; SetEntries({\"a\",\"b\",\"c\"}) ids 0 1 2; "
                    "entries twice: rawequal false, entry == false; Remove(2) of a selected 2 left selectedID 1.",
        "build": "952-4",
    },
    {
        "subject": "ui.InputField content, Setup and ONCONTENTCHANGED",
        "claim": "Call Setup before writing content: as made maxLength is 0 and a content write is dropped "
                 "without an error. Content is cut to maxLength. Setup with maxLength 0 reads back 255, -1 "
                 "reads 9999, and 100000 characters keep 9999. filterMode and maxLength are read-only; only "
                 "Setup sets them. content takes only a string (5 and nil raise). NUMERIC keeps the leading "
                 "digits and turns none into 0. A HIDDEN box reads content as empty. text.content is a "
                 "separate string, not what the box holds. Writing content fires ONCONTENTCHANGED a frame "
                 "or more later with reason 0, even when the value was the same.",
        "evidence": "api-check run 9 (952-4, 12-18): \"abc\" before Setup read \"\" with maxLength 0; Setup(.., 5) "
                    "and \"abcdefgh\" read abcde; NUMERIC \"12a\" read 12, \"abc\" read 0; HIDDEN \"abc\" read "
                    "\"\"; filterMode = 99 raised \"sol: cannot write to a readonly property\"; heard nothing "
                    "during the write, then (0 abc), for a new value and the same one. QUANTITY gave "
                    "1k=10000 1.5m=10000000 2b=2, not yet explained.",
        "build": "952-4",
    },
    {
        "subject": "SetPos and SetSize past 32 bits, and calls a frame",
        "claim": "x, y, width and height are signed 32-bit ints that wrap without an error: 2147483648 reads "
                 "-2147483648, -2147483649 reads 2147483647, 1e12 reads -727379968. 65536 and 100000 are kept. "
                 "Nothing breaks at 20000 calls a frame; the cost stays linear, about 1 us and 64 bytes a "
                 "SetPos or SetSize, 0.8 us and 100 bytes a GetComponent. A held GetComponent handle keeps "
                 "about 125 bytes.",
        "evidence": "api-check run 10 (952-4, 12-18) on an empty Layer read two frames later. 20000 a frame: "
                    "SetPos 19.1 ms +-1.7 and 1250 KB, SetSize 17.4 ms +-3.2 and 1250 KB, GetComponent "
                    "16.3 ms +-2.6 and 2012 KB. 10000 handles kept 1262 KB, the last still read x. The clock "
                    "was weak that run (5.63 ms read as 8.13 +-3.96).",
        "build": "952-4",
    },
    {
        "subject": "Making, destroying, reordering and subscribing parts",
        "claim": "MoveToFront and MoveToBack return true and ignore an extra argument; called with a dot "
                 "(no self) they throw. Each is about 1.2 us and 62 bytes a call, as is Text "
                 "SetAssociatedObject (0.8 us). A Subscribe plus keyed Unsubscribe pair is 5.6 us and 125 "
                 "bytes, so hooks set once beat hooks swapped per frame. Destroy makes 64 bytes and frees "
                 "about 120 bytes of Lua memory a label. Making and destroying a styled label (SetPos, "
                 "SetSize, font, colour, content) is 11 to 14 us and 400 bytes; a bare Layer 6 us and 240 "
                 "bytes. 1000 labels drawn cost about 1.1 ms a frame, 2000 about 2.8 ms.",
        "evidence": "api-check run 12 (952-4, 12-18), the parts suite. 5000 a frame: MoveToFront 6.49 ms "
                    "+-2.35, MoveToBack 6.13 +-1.74, SetAssociatedObject 3.84 +-1.51, all 312 KB; "
                    "Subscribe+Unsubscribe 27.96 +-1.56 and 625 KB. 1000 labels made and destroyed a frame "
                    "14.31 ms +-2.29 and 396 KB; 500 layers 3.12 +-2.32 and 121 KB. 500 destroyed at once "
                    "31.4 KB garbage, 58 KB freed. Clock: 4.98 ms read as 4.57 +-1.92.",
        "build": "952-4",
    },
    {
        "subject": "ui.Interface:GetComponent(interfaceID, staticID) does not exist",
        "claim": "The typed two-argument form is refused with 'no matching function call takes this number of "
                 "arguments'. It takes (staticID) or (staticID, categoryID, dynamicID); both find the same part "
                 "ui.Interfaces:GetComponent does (==). Each call makes about 163 bytes, more than "
                 "ui.Interfaces:GetComponent's 101, so hold the handle. A static id it doesn't have gives nil.",
        "evidence": "api-check runs 13 and 14 (952-4, 12-18): (1477, static) refused; (static) == the game area, "
                    "(static, cat, dyn) == our label. 5000 a frame: 2.22 ms +-1.17 and 815 KB. Working plugins "
                    "call it with the static id alone (dungeoneering-companion mapread, icon-spike, target-info).",
        "build": "952-4",
    },
    {
        "subject": "GetInterface, IterateDynamicComponents, Delete and paramsConfig",
        "claim": "GetInterface hands back a new object each call (== true, rawequal false), about 101 bytes, "
                 "and nil for -1 and 99999. IterateDynamicComponents visits children in id order, stops when the "
                 "callback returns true, ignores the visible argument for a hidden child, and builds a ~101 byte "
                 "handle per child visited; a non-function argument throws. ComponentCollection:Delete returns "
                 "true, then false for the same ids or ids never made, and GetChild is nil after. "
                 "ComponentParamsConfig:Get is about 0.3 us and 62 bytes; our own parts have valid false; an "
                 "unset param reads nil. Clearing 100 labels: DeleteAll made the least garbage (31 KB with the "
                 "remake) against Delete by id 37 KB and Destroy each 43 KB.",
        "evidence": "api-check run 13 (952-4, 12-18). 5000 a frame: GetInterface 503 KB, children visited 506 KB, "
                    "params Get 1.59 ms +-0.48 and 312 KB. Buff slot struct param read number 14575. Times "
                    "for the three clear ways were inside the clock's noise.",
        "build": "952-4",
    },
    {
        "subject": "Lookups against held handles, canvases and item buttons",
        "claim": "A held part's field read makes no garbage; every lookup builds a handle: "
                 "ui.Interfaces:GetComponent and each child walked by IterateDynamicComponents about 101 bytes, "
                 "Interface:GetComponent and ComponentCollection:GetChild about 163, GetInterface plus "
                 "GetComponent about 264. Reading .paramsConfig builds about 108 bytes and Get and CheckExists "
                 "63 each, so hold paramsConfig and skip CheckExists (Get gives nil for an unset param). "
                 "Delete by id makes 63 bytes a part; DeleteAll makes almost none at "
                 "any count. Button:SetAssociatedObject(id) leaves quantity 0, (id, 5) leaves 5; writing "
                 "associatedObjectID is about half the time and makes no garbage against 63 bytes a call. "
                 "Canvas Clear and AddText make 63 bytes a call; numElements counts AddText, Undo takes one "
                 "off, Clear empties it, Undo on an empty canvas does nothing. AddText takes a Vector4 colour "
                 "and an unknown font id (99999) without an error. A canvas made and destroyed is about 300 "
                 "bytes.",
        "evidence": "api-check run 15 (952-4, 12-18), clock weak (2.88 ms read as 1.29 +-1.75), so times are "
                    "rough. 100 lookups a change: GetInterface+GetComponent 26.4 KB, Interface:GetComponent "
                    "16.3, GetChild 16.3, Interfaces:GetComponent 10.1, IterateDynamicComponents 10.1, held 0. "
                    "500 deleted: Delete 31.5 KB, DeleteAll 0.3 KB. 100 buttons: associatedObjectID 0.018 ms "
                    "and 0 KB, SetAssociatedObject 0.040 ms and 6.3 KB. 5000 a frame: AddText 313 KB, Clear "
                    "312 KB. 500 canvases made and destroyed 152 KB.",
        "build": "952-4",
    },
    {
        "subject": "ui.Panel: vertical as made, and isVertical = false relays across",
        "claim": "A new Panel reads isVertical true and spacing 0. With spacing 4 three 10 high children sit at "
                 "y 0, 14, 28. Writing isVertical = false relays them across (x 0, 44, 88). Run 17 once read "
                 "them still in the column; run 19 repeated run 17's exact writes and got across, so that "
                 "read is not reproduced. Writing spacing relays 100 "
                 "children for almost nothing and no garbage, against 6.3 KB for SetY on each. UpdateLayout on "
                 "a 100 child Panel is about 18 us and 62 bytes; it returns nothing and is fine on a childless "
                 "label or twice running.",
        "evidence": "api-check run 17 (952-4, 12-18): across read 0,0 | 0,14 | 0,28. Run 18 (12-19): spacing 4, "
                    "two frames, isVertical = false, two frames: 0,0 | 44,0 | 88,0, the same after UpdateLayout "
                    "and after a spacing write. UpdateLayout 100 a frame 1.8 ms, 6 KB.",
        "build": "952-4",
    },
    {
        "subject": "ui.GroupBox defaults, and contentMargin 255",
        "claim": "A new GroupBox reads headerHeight 30, headerWidth 100, offsets 0, headerAlignment 0, and "
                 "contentMargin 255 on all four sides. Set contentMargin before trusting the content area, and "
                 "set it whole: contentMargin is read as a copy, so contentMargin.left = 3 reads back 255.",
        "evidence": "api-check run 17 (952-4, 12-18); the copy, run 18 (12-19).",
        "build": "952-4",
    },
    {
        "subject": "SetX/SetY/SetWidth/SetHeight percentages, scrolling, op cursors, AlignTo, Margin",
        "claim": "SetY(y, parentPct) adds parentPct of the parent's height; SetY(y, 0, selfPct) takes selfPct "
                 "of its own height off (10, 0, 0.5) on an 18 high label gave 1. SetWidth/SetHeight add the "
                 "parent percentage the same way. SetY takes an int only: a string is refused. A Layer is "
                 "scrollable as made; SetScrollPos clamps to 0 and to scrollHeight minus the height (5000 read "
                 "780 for 1000 in 220). SetOpCursor(99, c) grows numOpCursors to 100; ClearOpCursors sets it to "
                 "0. AlignTo(mode) sets both axes, AlignTo(h, v) each; AlignTo(99) is kept without a word. "
                 "Margin.new takes 0, 1 or 4 arguments; 2 is refused. Margin.new is 136 bytes. Every one of "
                 "these methods is 62 bytes a call; GetChild is 163.",
        "evidence": "api-check run 17 (952-4, 12-18): SetY 10, (10,0.5)=120, (10,0,0.5)=1 in a 220 parent; "
                    "SetWidth(50,0.5)=500 in 900; SetHeight(10,0.5)=120. 5000 a frame: 312 KB each setter, "
                    "GetChild 815 KB, Margin.new 679 KB.",
        "build": "952-4",
    },
    {
        "subject": "Canvas shapes: one call per shape, degenerate shapes kept",
        "claim": "AddLine, AddTriangle, AddSprite, AddRectangle and AddOutline each make 63 bytes a call, so "
                 "fewer calls a shape wins: AddOutline is a quarter of four AddLine, AddRectangle half of two "
                 "AddTriangle, and a tinted AddSprite fills a box for the same as AddRectangle. Zero thickness, "
                 "a zero-length line, a flat triangle, a negative width and sprite id -1 are all accepted and "
                 "counted in numElements.",
        "evidence": "api-check run 17 (952-4, 12-18): 100 outlines AddOutline 6.3 KB, 4 AddLine 25.1 KB, 4 "
                    "AddRectangle 25.1 KB; 100 fills AddRectangle 6.3 KB, AddSprite 6.3 KB, 2 AddTriangle "
                    "12.6 KB. 5000 a frame 313 KB each.",
        "build": "952-4",
    },
    {
        "subject": "ui.ComponentOpConfig:GetOpName(-1) reads junk memory",
        "claim": "GetOpName(-1) returns three bytes of junk that are not valid UTF-8, an out of bounds read, not "
                 "an error. Index 99 and any index on a part with no ops return \"\". Check 0 <= i < numOpNames "
                 "first. An op the game has blanked reads \"\" in place (the world map button's second op). "
                 "Reading opNames once beats GetOpName per index four to one.",
        "evidence": "api-check run 18 (952-4, 12-19): TOPLEVEL_V2_MINIMAP__WORLD_MAP numOpNames 5, names World "
                    "Map / \"\" / World Select / Skybox and Filter Settings / Toggle High Contrast Mode, opBaseName "
                    "\"\"; GetOpName(-1) gave bytes 0x98 0x94 0x8E, which broke the ledger's UTF-8 decode.",
        "build": "952-4",
    },
    {
        "subject": "ui.ComponentOpConfig: SetOpIDHidden versus TestOpIsHidden",
        "claim": "SetOpIDHidden(i, true) makes GetOpIDHidden(i) true and HasHiddenTests true, but TestOpIsHidden(i) "
                 "stays false on a part with no op i. ClearHiddenOps clears it. SetOpIDHidden takes index -1 and "
                 "99 without a word and a string for hidden is refused. Reading l.opConfig is about 108 bytes and "
                 "1.3 us each time: hold it.",
        "evidence": "api-check run 18 (952-4, 12-19): label answers false; true false true; cleared false. "
                    "100 labels' SetOpCursor, opConfig read each change 0.213 ms 17.1 KB, held 0.082 ms 6.3 KB.",
        "build": "952-4",
    },
    {
        "subject": "ui.Sprite has no AlignTo",
        "claim": "ui.Sprite:AlignTo is in the typings but is nil on a running client: calling it raises attempt "
                 "to call a nil value. ui.Text:AlignTo and ui.TextData:AlignTo exist.",
        "evidence": "api-check run 18 (952-4, 12-19): every Sprite AlignTo step, (mode), (h, v), 99 and a string.",
        "build": "952-4",
    },
    {
        "subject": "Config copies: no content or spriteID, and SetConfig takes only a copy",
        "claim": "GetConfigCopy gives a userdata, not a table. rgba and alignHorizontal can be written on it, "
                 "but a Text copy will not take content and a Sprite copy will not take spriteID (\"cannot set "
                 "(new_index)\"), though the typings list both. SetConfig refuses a plain Lua table, nil, and a "
                 "TextData config passed to a SpriteData. A kept copy is the cheap way: SetConfig is 62 bytes, "
                 "GetConfigCopy about 150 more. Writing rgba and alignment fields directly makes none.",
        "evidence": "api-check run 18 (952-4, 12-19): 100 labels restyled, fields 0.044 ms 0 KB, SetConfig with "
                    "kept copies 0.030 ms 6.3 KB, GetConfigCopy each 0.113 ms 21.4 KB. TextData and SpriteData "
                    "SetConfig of a changed rgba read back 11223344.",
        "build": "952-4",
    },
    {
        "subject": "ui.Slider Setup and SetValue",
        "claim": "Setup(10, 3) gives min 0 max 10 value 3 numValues 10. Setup(0, 100, 50, 10, 5) gives numValues "
                 "20, scale 10, rate 5. Setup({a, b, c}, 2) gives max 2, numValues 2, value 2, valueLabel c. A "
                 "Setup it refuses (current past max, min above max) returns false and keeps the old state; a "
                 "string max raises. SetValue returns true even when the value is unchanged, false out of range "
                 "with the value kept. Writing value makes no garbage.",
        "evidence": "api-check run 18 (952-4, 12-19).",
        "build": "952-4",
    },
    {
        "subject": "Pos, Size, position and size copies; scrolling and xyGlobal",
        "claim": "Reading position or size gives a copy: position.x = 50 moves nothing, position = Pos.new(x, y) "
                 "does. Pos.new is about 155 bytes, Size.new 147; three arguments are refused. Assigning a new "
                 "Pos to 100 labels costs twice SetX and 2.5 times the garbage. SetX(x, 0, selfPct) takes selfPct "
                 "of its own width off. SetX/SetWidth/SetHeight keep negatives, round fractions (10.6 to 11), "
                 "keep 1000000, refuse strings. SetScrollSize keeps negative and zero sizes and scrollable stays "
                 "true. After SetScrollPos(0, 300) a child's y and xyGlobal.y are unchanged, so xyGlobal does not "
                 "count scroll. Scrolling a layer is 25 times cheaper than SetY on 100 children.",
        "evidence": "api-check run 18 (952-4, 12-19): SetX 10, (10,0.5)=460, (10,0,0.5)=-34 on an 88 wide label "
                    "in 900; scroll answer 300 420; 300 420. 100 labels moved: SetX 0.105 ms 6.3 KB, SetPos 0.161 "
                    "ms, Pos.new 0.211 ms 15.6 KB.",
        "build": "952-4",
    },
    {
        "subject": "Gradients, statics, shapes by name: what run 18 measured",
        "claim": "AddGradientH/V take ints or Vector4s, one element each; one gradient is a tenth of eight "
                 "stripe rectangles in time and an eighth in garbage. IterateStaticComponents visits in id order, "
                 "true stops it, about 163 bytes a walk; a packed id lookup finds one static for less. "
                 "ShapeData.IsRegistered is 62 bytes a call: keep names in a Lua table. ShapeList.Draw by a "
                 "registered name with one kept settings table makes no garbage, 1000 a frame in about 6 ms. "
                 "Register plus Unregister is about 186 bytes a pair. DeleteAll on an empty layer is fine and "
                 "ids are reused after it.",
        "evidence": "api-check run 18 (952-4, 12-19): MINIMAP_HUD_MIXED statics 9,12,13,21,22,23,26,27,28. "
                    "100 boxes gradient 0.097 ms 6.3 KB, 8 stripes 0.946 ms 50.1 KB.",
        "build": "952-4",
    },
    {
        "subject": "ui.Button and ui.Check fields",
        "claim": "isToggled stays false unless canToggle is set first. Writing value or isToggled fires no "
                 "ONBUTTONPRESSED. A button's label is its text.content, both ways, and survives a "
                 "stylesheet set after it. buttonSize keeps one byte (300 reads 44). value and isToggled "
                 "take only booleans, label only a string; nil raises. alignment and mode take 99 "
                 "without a word. Each .text read is a new table (rawequal false, == true), about 110 "
                 "bytes of garbage, so write label, not text.content.",
        "evidence": "api-check run 9 (952-4, 12-18): as made Button canToggle false, isToggled false, mode 1, "
                    "label \"\", associatedObjectID -1; Check value false, label \"\", buttonSize 0, alignment "
                    "-1. 20 labels a change: label 0.003 ms and no garbage, text.content 2.2 KB.",
        "build": "952-4",
    },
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
                 "Unsubscribe with a key throws too on a component with no hooks at all; with other "
                 "hooks on it, it doesn't. Avoid the throwing forms: see the entry on API calls that throw.",
        "evidence": "On a component with no hooks at all both throw \"Component doesn't have any "
                    "active hooks\" (952-4). UnsubscribeAll has also thrown \"Component doesn't have "
                    "any active hook of type ONBUTTONPRESSED\" (951-3), and keyless "
                    "Unsubscribe(ONMOUSEOVER) on a layer holding only ONCLICK threw \"... any active "
                    "hook of type ONMOUSEOVER\" (952-4). Keyed Unsubscribe of a key "
                    "never subscribed, and the same keyed Unsubscribe twice, did not throw (952-4). "
                    "Keyed Unsubscribe(ONCLICK, \"never\") on a fresh ui.Text with no hooks threw "
                    "\"Component doesn't have any active hooks\" (952-4, api-check run 4, 12-17). "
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
    {
        "subject": "ObjStackEntity:GetEntry counts from 1",
        "claim": "Entries are 1 to stackSize. Entry 0 raises \"Invalid ObjStack entry index 0, valid index for "
                 "this ObjStack is 1\", and the client prints that as an [ERROR] line even when a pcall "
                 "catches it, so a guarded probe still fills the console.",
        "evidence": "api-check run 19 (952-4, 12-19): every ground stack at three spots refused index 0; a "
                    "2 entry stack named its range 1 -> 2. Each refusal printed one [ERROR] under the plugin's "
                    "own id while the pcall returned normally.",
        "build": "952-4",
    },
    {
        "subject": "NPCEntityAdded hands over an npc not placed yet",
        "claim": "The payload's npc has its tile, uid and config, but position reads 0,0,0 and its aabb is the "
                 "empty box (min 3.4e38, max -3.4e38) for most adds. Read position and aabb a frame later, "
                 "from NPCList, not from the event.",
        "evidence": "api-check run 19 (952-4, 12-19): Farmer, Chicken, Imp, Scorpion, Unicorn and a nameless "
                    "1027 all added with pos 0,0,0 and the float max box; one Silver merchant add already "
                    "had a real position. The same npcs read from NPCList.All had real boxes.",
        "build": "952-4",
    },
    {
        "subject": "Event.ChatMessage needs chatAccess, and a plugin can grant it itself",
        "claim": "With no chatAccess a plugin's ChatMessage handler never runs, chat typed or not. "
                 "ExecuteConsoleCommand(\"ppr <folder>\") then \"ppe <folder> chatAccess\" at load turns it on "
                 "for that load, the way quest-dev gets httpAccess. ppe takes httpAccess, chatAccess and "
                 "trackingAccess; ppd takes them away.",
        "evidence": "api-check run 19 (952-4, 12-19): two lines typed in public chat, 60 s, no ChatMessage. "
                    "The same phase after a load that ran ppr and ppe chatAccess heard the next chat line. "
                    "The developer docs' managing page lists the three permission names.",
        "build": "952-4",
    },
    {
        "subject": "MiniMenu events: hundreds a second, and errors that are not the plugin's",
        "claim": "MiniMenuEntryAdded fires for every entry each time the menu is rebuilt, which is every frame "
                 "while the mouse is over the world: 4,623 in 60 s of typing in chat, 634 in a right-click. "
                 "MiniMenuReady fires once a rebuild. Now and then the client logs \"Event MiniMenuEntryAdded "
                 "callback error\" with an entry's option text as the message (\"Cancel\"), or \"Event "
                 "MiniMenuReady callback error\" with the entry count (\"2\", \"4\"), under plugin id -1. "
                 "The handler never ran; keep work in these handlers to a counter or a flag.",
        "evidence": "api-check run 19 (952-4, 12-19): every handler body was wrapped in pcall and still the "
                    "errors appeared, tagged -1 rather than the plugin's id, about once a phase.",
        "build": "952-4",
    },
    {
        "subject": "LocList.ByName walks every loc and is the slowest search",
        "claim": "About 1.1 ms a call with roughly 1,600 locs loaded, 2.5 times LocList.All (0.43 ms) "
                 "though with a fifth of its garbage. NPCList.ByName is about 0.02 ms. Search once and keep "
                 "the result; never call LocList.ByName per frame.",
        "evidence": "api-check run 19 (952-4, 12-19), Ardougne: 10 a frame 11.5 ms and 32 KB, 100 a frame "
                    "109.5 ms and 319 KB. LocList.All 10 a frame 4.3 ms and 1,662 KB.",
        "build": "952-4",
    },
    {
        "subject": "Config copies: alpha is 0-255 on text and 0-1 on sprites",
        "claim": "ui.Text:GetConfigCopy() reads alpha 255, font -1, maxLines 0 and content nil; "
                 "ui.Sprite:GetConfigCopy() reads alpha 1.0, isTiling false and spriteID nil. Writing content "
                 "or spriteID on a copy raises \"cannot set (new_index)\". On a plain ui.Text, SetConfig with "
                 "rgba changed read back ffffffff through l.rgba while alignHorizontal took; on a Check's "
                 "text the same change read back through GetConfigCopy(). Not settled which read is wrong.",
        "evidence": "api-check run 19 (952-4, 12-19) and run 18 for the Check: 11223344 written, read "
                    "11223344 via the copy, ffffffff via the part.",
        "build": "952-4",
    },
    {
        "subject": "PersistentDB:Delete costs about 29 ms a call",
        "claim": "Delete blocks for about 29 ms; a Set* is about 0.04 ms and a Get about 0.0004 ms. 100 "
                 "Deletes in one frame go past the 1000 ms limit. Delete only on a user action, never in a "
                 "loop, and prefer overwriting a key to deleting it. Delete returns true for a key that "
                 "was never set.",
        "evidence": "api-check run 20 (952-4, 12-19): SetInt plus Delete pairs, 10 a frame 288.8 ms; 100 "
                    "and 1000 a frame stopped at the limit. SetInt 1000 a frame 41.1 ms, Get 5000 2.0 ms.",
        "build": "952-4",
    },
    {
        "subject": "PersistentDB: a write that changes the stored value costs about 16 ms",
        "claim": "SetInt of a new value on one key costs 15.8 ms; SetInt of the value already stored costs "
                 "0.06 ms. So the client writes through only on a change, and that write blocks the frame. "
                 "Every Set* and Delete is the same: two changing writes in a frame cost about 33 ms, a "
                 "Delete about 29. Run 20's cheap Set* figures (0.04 ms) were the same value each time. "
                 "Keep settings in Lua, compare before you save, and save on a user action or at most once "
                 "every few seconds, never every frame.",
        "evidence": "api-check run 29 (952-4, 12-20): one key, same value 0.061 ms +-0.013 (x512), new value "
                    "15.846 ms +-0.854 (x1). Run 28 ways rows, two changing writes 33.3 to 34.3 ms.",
        "build": "952-4",
    },
    {
        "subject": "PersistentDB:CheckExists is about 60 times a Get",
        "claim": "CheckExists costs about 0.025 ms a call against about 0.0004 ms for Get. To ask whether "
                 "a key is saved, test Get(key) ~= nil. IterateEntries walks every key of the plugin: "
                 "1,684 keys took 1.25 ms and made 201 KB of garbage.",
        "evidence": "api-check run 20 (952-4, 12-19): CheckExists 1000 a frame 24.8 ms, 5000 145.8 ms; "
                    "ways row CheckExists 0.045 ms vs Get and nil test under 0.0018 ms.",
        "build": "952-4",
    },
    {
        "subject": "PersistentDB number types: SetInt is 32 bit, floats are 32 bit",
        "claim": "SetInt keeps the low 32 bits (2^53 + 1 reads back 1) and takes 1.5 without an error. "
                 "SetFloat stores a 32-bit float (0.1 reads 0.10000000149012). Set(7) reads back 7.0 and "
                 "is neither INT nor STRING to CheckExistsTyped. A typed getter on a key of another type "
                 "returns nil. Set with nil or a function raises; Set with a Vector3 returns true and "
                 "reads {}. Use SetString or SetStructuredData for big numbers and ids.",
        "evidence": "api-check run 20 (952-4, 12-19), answer and refuse rows.",
        "build": "952-4",
    },
    {
        "subject": "PersistentDB size limits",
        "claim": "SetString takes 64 KB and returns false for 256 KB. SetStructuredData returns false for "
                 "a 1,000 entry table; it keeps a list with a hole as sparse keys ({1, nil, 3} reads "
                 "{1=1 3=3}) and returns true for a table holding a function. An empty key \"\" works.",
        "evidence": "api-check run 20 (952-4, 12-19), refuse rows.",
        "build": "952-4",
    },
    {
        "subject": "GetParamValue on a param the config lacks returns the default",
        "claim": "config:GetParamValue(param) gives the param's default, not nil, when the config lacks "
                 "it (ATTACKRATE reads 4 on a quest, struct and map element), so use HasParam to tell "
                 "them apart. The argument must be the config.Param userdata: its .id raises.",
        "evidence": "api-check run 20 (952-4, 12-19): Quest, Struct, Seq, MapElement 4; Obj lacking "
                    "QUEST_RELEASE_YEAR 0; HasParam false on the lacking ones.",
        "build": "952-4",
    },
    {
        "subject": "Lookups that miss: Enum, DBRow, Inventory.Find",
        "claim": "Enum:GetOutputValue of an input the enum lacks returns \"\" on a string enum; a string "
                 "input returns nil and the client prints \"invalid ValueType (0)\". DBRow:GetColumnValues "
                 "counts columns from 1; column 99 returns an empty list and the client prints the valid "
                 "range. Inventory.Find(99999) returns an object, not nil.",
        "evidence": "api-check run 20 (952-4, 12-19), refuse rows; the client lines are tagged "
                    "[ERROR] in the console even though nothing raised.",
        "build": "952-4",
    },
    {
        "subject": "Font measuring: strings only, and wrap width 1",
        "claim": "GetStringWidth raises for a number, so tostring it first. At wrap width 1 "
                 "GetStringLineCount said 92 lines and SplitString 8 for the same text. Negative line "
                 "spacing gives a negative height (-10 for 8 lines at -4).",
        "evidence": "api-check run 20 (952-4, 12-19), refuse rows on the long test line.",
        "build": "952-4",
    },
    {
        "subject": "Inventory reads: count with GetTotal, not GetSlots",
        "claim": "Inv:GetSlots builds about 2.8 KB of garbage a call (28 slot objects). Counting one "
                 "item: GetTotal(id) is under 0.002 ms with no garbage; GetSlots and add up 0.022 ms and "
                 "8 KB; GetSlot 28 times 0.045 ms and 9 KB. Most other client calls that return a value "
                 "make about 62 bytes each.",
        "evidence": "api-check run 20 (952-4, 12-19): GetSlots 1000 a frame 13.5 ms and 2,777 KB; "
                    "params, enum and font calls 62-63 KB per 1000.",
        "build": "952-4",
    },
    {
        "subject": "pairs(SkillType) finds only FromID",
        "claim": "SkillType.ATTACK reads a number, but pairs(SkillType) yields one entry, FromID, a "
                 "function: the skills are not enumerable. Passing it on to Player.GetLevelGameplay raises "
                 "\"expected number, received function\". Walk ids with SkillType.FromID(id), which gives "
                 "the name. A bad skill id (999) raises, but the client's own message breaks: "
                 "\"invalid option '%u' to 'lua_pushfstring'\".",
        "evidence": "api-check run 21 (952-4, 12-19): five ways rows stopped; refuse row skill 999. "
                    "Run 22: pairs saw 0 numbers, others \"FromID function\".",
        "build": "952-4",
    },
    {
        "subject": "Maths objects: garbage per call",
        "claim": "Each new client object is garbage: Vector3 about 81 bytes, Rect 85, Vector4 100, "
                 "CoordGrid 144, AABB 178. A Vector op that returns a vector (Min, Max, Cross, Rotate) "
                 "makes about 287; AABB:Intersects and AddAABB about 527. Offsetting 100 points: "
                 "Vector3.new each 0.181 ms and 14.4 KB, writing x/y/z on 100 kept vectors 0.012 ms and "
                 "none. Mouse.GetX and GetY make none; GetPosition makes a Vector2.",
        "evidence": "api-check run 21 (952-4, 12-19), limit rows at 1000 and 5000 a frame, ways rows.",
        "build": "952-4",
    },
    {
        "subject": "Rect and AABB methods change the object",
        "claim": "Rect Grow, Shrink, Scale, Translate and AABB AddPosition, AddAABB, Scale, ScaleFromCentre, "
                 "Translate change the object and return nothing; Rect GetUnion and GetIntersection return "
                 "a new Rect. Copy first if the original is shared. Rect Scale(2) grows from 0,0, not the "
                 "centre (0,0 10x10 became 0,0 20x20).",
        "evidence": "api-check run 21 (952-4, 12-19), answer rows read the object after each call.",
        "build": "952-4",
    },
    {
        "subject": "Maths calls that take bad input quietly",
        "claim": "Quaternion.fromMatrix and Matrix33.fromQuaternion take a string and return an object. "
                 "Vector Abs, Ceil, Floor and Normalise ignore an argument. Normalise of the zero vector "
                 "gives 0,0,0, not NaN. Most other Vector, Rect and AABB methods raise on a wrong type.",
        "evidence": "api-check run 21 (952-4, 12-19), refuse rows.",
        "build": "952-4",
    },
    {
        "subject": "ScreenConvert never says off screen",
        "claim": "CoordGridToScreen of a tile 100 away gave 2596,-334, and Vector3ToScreen of a point far "
                 "below the map gave 960,1144 on a 1920x1104 view; ScreenToCoordFine(-50, -50) still gives "
                 "a point. Check the result against the screen yourself.",
        "evidence": "api-check run 21 (952-4, 12-19), answer rows.",
        "build": "952-4",
    },
    {
        "subject": "Fine coords made from a tile have y 0",
        "claim": "CoordFine.FromCoordGrid and CoordGrid:ToCoordFine give y 0; fill it from "
                 "World.GetGroundHeight (1008 under me while my own y read 1013). GetGroundHeight with "
                 "the level one too high still returned a height and true (2096).",
        "evidence": "api-check run 21 (952-4, 12-19), Ardougne.",
        "build": "952-4",
    },
    {
        "subject": "HTTPRequest: pass a callback, read successful not cancelled",
        "claim": "r:Get() with no callback still finishes, then the client prints \"attempt to call a "
                 "nil value\" tagged plugin -1. r.cancelled reads true on every finished request, a 200 "
                 "included, so test r.successful or r.failed. Cancel in the frame it started never calls "
                 "the callback and leaves error 42 \"ErrorCallback aborted\"; Cancel after it finished "
                 "raises \"Attempting to modify an HTTP request outside of its origin environment\". "
                 "url, path and baseURL read empty or nil after new.",
        "evidence": "api-check run 22 (952-4, 12-19), against the local harvest server: 10 Gets in one "
                    "frame done in 1 frame, 50 in 3; a closed port failed after 21 frames with error 7.",
        "build": "952-4",
    },
    {
        "subject": "Permissions granted from the plugin itself take at once",
        "claim": "At load, ExecuteConsoleCommand(\"ppr <plugin>\") then \"ppe <plugin> <name>\" for each "
                 "permission: HasPermission read false for all three before and true straight after, in "
                 "the same load. With chatAccess, five Chat.AddMessage lines in one frame were all heard "
                 "by ChatMessage a frame later, type 33 (PLUGIN).",
        "evidence": "api-check run 22 (952-4, 12-19).",
        "build": "952-4",
    },
    {
        "subject": "game.options: Set refuses out of range, rounds fractions",
        "claim": "43 options, each with setting, min, max and labels. Option:Set(max + 1) and Set(min - 1) "
                 "return false and leave the setting; Set(1.5) returns true and reads 2. Writing .setting "
                 "works as well and reads back at once. GetLabel past the range gives \"Unknown\"; on an "
                 "option without labels (a volume) it gives nil. CheckIsValidSetting is false at min - 1 "
                 "and max + 1 and raises on a string.",
        "evidence": "api-check run 22 (952-4, 12-19), on VolumeLoginMusic only, put back each time.",
        "build": "952-4",
    },
    {
        "subject": "PluginResource:Load returns a code",
        "claim": "Load returns 0 when it loads, 2 for a file that isn't the format it is named as (a text "
                 "file called .png), 3 for a png past the size limit (1100 px wide), and the client prints "
                 "[ERROR] for both. A text file called .ogg loads with 0: sounds are not checked. Loading "
                 "twice gives 0 both times. A resources/ subfolder appears in Plugin.resources as a table. "
                 "Unload while a sprite shows it clears loaded and inUse.",
        "evidence": "api-check run 22 (952-4, 12-19), resources/ dot, more/dot, wide, bad_image, bad_sound.",
        "build": "952-4",
    },
    {
        "subject": "audio.Play takes any id; id.Sound walks id then name",
        "claim": "audio.Play(-1, params) and audio.Play of a text file called .ogg both return a "
                 "SoundInstance; audio.Play(nil) and audio.Play(a name string) raise. pairs(id.Sound) "
                 "yields the id as the key and the name as the value, like the other id tables, so walk "
                 "for value, name in pairs(id.Sound). SoundPlaybackParams.new defaults: type 7, bus 1, volume 1.0, loops 0, "
                 "delay 0, shape 4, level -1, min 0, max 1, origin 0,0,0.",
        "evidence": "api-check run 22 (952-4, 12-19); every row that played the lowest id.Sound raised "
                    "\"no matching function call\".",
        "build": "952-4",
    },
    {
        "subject": "Sound instances: start late, ids are not sound ids",
        "claim": "id.Sound holds 60,936 entries, lowest id 1. audio.Play returns a SoundInstance whose id is "
                 "its own (980 for sound 1), and isPlaying reads false straight after Play and 2 frames on; "
                 "it read true 60 frames on. Pause sets isPaused, Resume clears it; Pause after Stop, Resume "
                 "when not paused, Start while playing and Stop twice change nothing and raise nothing. "
                 "audio.Stop(instance id) and audio.StopSoundsUsingResource(sound id) both stop. Not settled: "
                 "a sound held with delayTick 100000 then Start() or Start(5) never read playing in 240 frames.",
        "evidence": "api-check run 23 (952-4, 12-19), every sound at volume 0. 100 Plays a frame about 2 KB "
                    "of garbage.",
        "build": "952-4",
    },
    {
        "subject": "Skills are ids 0 to 28",
        "claim": "SkillType.FromID(id) names ids 0 (ATTACK) to 28 (NECROMANCY): 29 skills. Reading every "
                 "skill's level or xp costs about 0.003 to 0.006 ms in all and makes no garbage, so there is "
                 "no need to cache levels.",
        "evidence": "api-check run 23 (952-4, 12-19), ways rows over the 29 ids.",
        "build": "952-4",
    },
    {
        "subject": "Achievement reads",
        "claim": "On Cook's Assistant and Quest Cape: complete read nil, progress -2 and 2232. "
                 "GetSubItemCompletionCountForRequirementGroup(0) gave 1 and 277; a group past the count "
                 "gives -1. GetPrereqGroupComplete(-1) and (999) return true, so check the group count first.",
        "evidence": "api-check run 22 (952-4, 12-19), config.Achievement.QUEST_COOKS_ASSISTANT and "
                    "CHEEVO_ALL_QUESTS.",
        "build": "952-4",
    },
    {
        "subject": "PersistentDB:Clear and calls without a permission",
        "claim": "PersistentDB:Clear() returns true and empties only the calling plugin's save; a key "
                 "written after it survives a reload. With httpAccess or chatAccess taken by ppd, "
                 "HTTPRequest:Get and Chat.AddMessage raise \"This plugin doesn't have the required ... "
                 "permission\". Get twice on one request raises \"already being executed\". "
                 "ExecuteConsoleCommand with a command that doesn't exist returns nothing and raises nothing.",
        "evidence": "api-check run 22 (952-4, 12-19); Clear ran in the api-check-clear plugin's own save, "
                    "50 keys to 0.",
        "build": "952-4",
    },
    {
        "subject": "ComboField:UnselectAll wants a boolean",
        "claim": "ComboField:UnselectAll() with no argument raises \"stack index 2, expected boolean, received "
                 "no value\"; pass the events flag, UnselectAll(false). The docs show no argument. "
                 "ComboField:Select(n) does not take an id: it picks the n-th entry, counting from 1, in "
                 "alphabetical label order. Labels c, a, b added as ids 1, 2, 3: Select(1) chose a (id 2), "
                 "Select(2) b (id 3), Select(3) c (id 1). With \"Entry 1\" to \"Entry 10\", Select(5) chose "
                 "Entry 4 because Entry 10 sorts second. selectedID then reads the real id. Select returns "
                 "nothing.",
        "evidence": "api-check runs 18, 24, 25 and 26 (952-4, 12-19).",
        "build": "952-4",
    },
    {
        "subject": "ui.Line.width is the stroke, not the part",
        "claim": "On a ui.Line, .width is the line's thickness and hides the component width: after "
                 "SetSize(200, 1) l.width reads 1, and l.width = 10 changes the stroke. Keep the part's width "
                 "in Lua. Kept lines are cheap to change: flipping invert on 100 lines 0.028 ms, against "
                 "0.089 ms and 6 KB of garbage to redraw 100 AddLine strokes on one Canvas.",
        "evidence": "api-check run 24 (952-4, 12-19).",
        "build": "952-4",
    },
    {
        "subject": "ui.Model: visible read-only, rotation unusable from Lua",
        "claim": "Writing .visible on a ui.Model raises \"cannot write to a readonly property\". Reading "
                 "m.rotation and indexing it raises \"not recognized as a container\"; writing it with a "
                 "Vector3.new raises \"does not properly reflect the desired type\"; turn a model with "
                 "SetTransform. m.rotation is a userdata named sol.jag::math::Vector3T that is not the Lua "
                 "Vector3 type. worldOffset and screenOffset read normally (0,0,0 after SetTransform). "
                 "A new model reads modelType 1, modelID1 -1; environment.ambient defaults to "
                 "0.9, not the docs' 2.0. SetAssociatedObject(995) with no quantity reads quantity 0. SetModel "
                 "with type 99 and SetAssociatedObject(-5) return nothing and raise nothing.",
        "evidence": "api-check run 24 (952-4, 12-19).",
        "build": "952-4",
    },
    {
        "subject": "Model and ModelGroup costs and cameras",
        "claim": "Making and destroying a ui.Model costs about 0.3 ms (50 in a frame 14.6 ms) and a ModelGroup "
                 "about 0.4 ms (50 in 20.8 ms), against 0.017 ms for a ComboField and 0.008 ms for a Line. "
                 "ModelGroup:AddCamera() with no camera raises, though the docs allow it; pass a camera made "
                 "with ui.ModelCameraInfo.new(). ui.ModelCamera, the docs' name, is nil. SwitchCamera to a missing index returns false and keeps the active one; "
                 "deleting the active camera leaves activeCameraID -1. Swapping views: keep two cameras and "
                 "SwitchCamera, about half the cost of deleting and adding one.",
        "evidence": "api-check run 24 (952-4, 12-19), churn and ways rows.",
        "build": "952-4",
    },
    {
        "subject": "ModelGroup:GetCamera gives a copy; camera setters check little",
        "claim": "GetCamera needs the index (GetCamera() raises) and returns a copy: SetFOV(30) on it left the "
                 "group's camera and activeCamera at 90. Each GetCamera builds about 390 bytes, so read it once. "
                 "On the copy, SetFOV(45, 500) after SetFOV(60, 0) still read 60 and no transition; SetClipPlanes "
                 "takes far before near (500, 10) as given; StartTransition(99) raises nothing. Position, lookAt "
                 "and yawPitchRoll read back as set.",
        "evidence": "api-check run 26 (952-4, 12-19).",
        "build": "952-4",
    },
    {
        "subject": "NPCCustomisation:SetModelSlot wants all five arguments",
        "claim": "SetModelSlot(slot, model) and (slot, model, scale) raise \"expected number, received no "
                 "value\": pass scale, translation and rotation too, though the docs mark them optional. "
                 "SetModelSlotRecolour and SetModelSlotRematerial return false for slot 16 rather than raising. "
                 "NPCCustomisation.new(true) reads isPlayerClone false and an empty model list. ui.RadioGroup "
                 "has no HasEntry in game (nil), like SetEntries.",
        "evidence": "api-check run 26 (952-4, 12-19).",
        "build": "952-4",
    },
    {
        "subject": "Reading list and radio state from the client: keep it in Lua",
        "claim": "Asking a List, Carousel, ComboField or RadioGroup 100 times (HasEntry, GetEntryEnabled, "
                 "GetEntryVisible, GetOptionEnabled, GetSelectedValue, GetSelectedLabel) costs 0.033 to 0.07 ms "
                 "and 6.3 KB of garbage, against about 0.002 ms and none from a Lua copy. Setting the same "
                 "value again is cheap (about 1 to 3 us a call) but still 62 bytes. Rebuilding a Model or a "
                 "ModelGroup to change what it shows costs about 0.7 ms a change; SetModel on a kept one 0.002 ms. "
                 "A RadioGroup with SetSelectionLimits(0, 3) refuses a fourth choice.",
        "evidence": "api-check run 26 (952-4, 12-19), ways and limit rows.",
        "build": "952-4",
    },
    {
        "subject": "ComponentOpConfig:GetOpCursor(-1) kills the client",
        "claim": "GetOpCursor(-1) on a fresh label's opConfig closed the whole client. Like GetOpName(-1), it "
                 "reads outside the op list, and here the read is fatal. TestOpIsHighPriority(-1) and "
                 "GetOpIDHidden(-1) came back without a crash in the same run, so a -1 read is not always "
                 "fatal, but none of them is safe: keep op indexes at 0 or above. ClearOpNames(5), the step "
                 "before, ran fine: the extra argument is ignored.",
        "evidence": "api-check run 27 (952-4, 12-19): step 192 (GetOpCursor op -1) left as running in the save; "
                    "the resume named it and skipped it, 191 (ClearOpNames(5)) done.",
        "build": "952-4",
    },
    {
        "subject": "PagedLayer:GetPageLabel past the last page reads junk",
        "claim": "On a three page layer GetPageLabel(9) returned a string of junk bytes, not nil or an error. "
                 "SetPageLabel(9) and SetPageEnabled(9) return nothing and change nothing. Check the page "
                 "count in Lua before a page read. Labels and icons are typed: SetPageLabel wants a string, "
                 "SetPageIcon a sprite id number.",
        "evidence": "api-check run 27 (952-4, 12-19), answer and refuse rows.",
        "build": "952-4",
    },
    {
        "subject": "Op filters: what the reads give back",
        "claim": "GetOpNameHidden and GetOpNameHighPriority return an OpNameFilter object even with none set; "
                 "use HasHiddenTests or HasHighPriorityTests to ask. OpNameFilter('Examine', true, false):Test "
                 "matches 'examine' (case ignored) but not 'Examine all'. SetOpIDHighPriority on a part with "
                 "no ops reads back true from GetOpIDHighPriority but TestOpIsHighPriority still says false. "
                 "GetOpCursor on an op never set returns -1. The setters want an OpNameFilter: a string or nil "
                 "throws.",
        "evidence": "api-check run 27 (952-4, 12-19), answer and refuse rows.",
        "build": "952-4",
    },
    {
        "subject": "Run 27 costs: entities, filters and config copies",
        "claim": "ShapeList.DestroyEntity costs about 0.22 ms a call, 20 times a DestroyInstance (0.01 ms by "
                 "name, 0.025 ms by the instance); 50 entity make and destroy pairs took 15 ms of a frame. "
                 "Reading an op filter back makes about 163 bytes, setting one about 226; GetConfigCopy on a "
                 "Text or Sprite about 150. GetAllInstances or GetAllEntities with 10 in the list makes 1.2 KB "
                 "a call. Canvas Undo then AddLine is cheap; Clear and 100 strokes again is 0.077 ms. "
                 "UnsubscribeAll(ONCLICK) beats three Unsubscribes. Every read from the client is about 40 to "
                 "90 times a read from a Lua copy.",
        "evidence": "api-check run 27 (952-4, 12-19), ways and limit rows.",
        "build": "952-4",
    },
    {
        "subject": "DBRow and DBTable columns count from 1",
        "claim": "GetColumnValueCount, GetColumnValueTypes, GetColumnHasDefaultValues and "
                 "GetColumnDefaultValues take a column from 1; a 9 column table is 1 to 9. The cache's own "
                 "dumps count from 0, so add 1. Column 0 or past the end prints \"column index N out of "
                 "valid range 1 -> 9\" to the console and returns 0, an empty table or false, no error. "
                 "Type 36 is a string. INVENT_PERK_TABLE column 9 reads has default true, default false.",
        "evidence": "api-check run 28 (952-4, 12-20), answer and refuse rows and the console.",
        "build": "952-4",
    },
    {
        "subject": "Run 28 finds: lists, maths and the rest",
        "claim": "LocList calls are slow where NPCList ones are not: All 1.4 ms and 169 KB with 1,868 locs "
                 "loaded, ByName 1.65 ms, ByConfig, ByConfigID, ByParentConfig and Filter 0.06 to 0.08 ms, "
                 "ByDistance(c, 10, true) 0.035 ms; every NPCList finder is under 0.004 ms with 26 npcs, "
                 "except Filter with a func, 0.035 ms. ObjStackList.ByName is 0.018 ms against 0.002 for "
                 "ByConfig. The client's AABB and Vector3 calls cost 5 to 10 times the same sums in plain "
                 "Lua and make 3 to 6 times the garbage; one-call conversions (ToPacked, ScreenConvert, "
                 "CoordFine to CoordGrid) cost about the same as Lua. Rect:Contains takes (x, y) or a Rect, "
                 "not a Vector2. A Quaternion has no x, y, z or w to read. IterateEntries over about 6,500 "
                 "keys took 4.8 ms and 386 KB. CheckExistsTyped is about 0.04 to 0.07 ms, 30 times a GetInt "
                 "and nil test. Starting an HTTPRequest costs about 0.16 ms. Enum:HasOutputValue with a "
                 "number on a string enum, or nil, returns false and prints \"invalid ValueType (36)\". "
                 "Font:GetSplitStringLine past the last line returns \"\". All() ignores an extra argument. "
                 "ObjStackEntity:HasObj wants a config, not an id. Achievement group -1 or 99 reads -1.",
        "evidence": "api-check run 28 (952-4, 12-20), all rows.",
        "build": "952-4",
    },
    {
        "subject": "audio: Play is cheap, but an instance can die under you",
        "claim": "Play then Stop costs about 0.04 to 0.14 ms a pair whichever Stop is used; 10 pairs in a "
                 "frame stay under 1.7 ms. Walking id.Sound is the slow part (about 24 ms and 200 KB): "
                 "find the id once. At volume 0 a sound looped 100 times read playing, then paused after "
                 "Pause, then isPaused and isPlaying both false after Resume, and a kept instance was dead "
                 "a frame later: Pause, Resume or the instance's own Stop on it raises \"Attempting to use a "
                 "dead sound instance\". Stop in the frame of the Play works, and audio.Stop(id) by id never "
                 "raised. Play with delayTick 100000 sometimes returns nil, and Start(0) on a held one never "
                 "read playing. Keep the id and stop with audio.Stop(id); pcall instance calls made frames "
                 "later. Volume is not the cause: with numLoops 1000, a sound at 0 and one at 0.01 both "
                 "read playing 2 frames on and not playing 30 frames on, so numLoops did not keep the "
                 "lowest id.Sound alive. Play also returned nil now and then for a plain sound. Pause and "
                 "Resume are cheap in the frame of the Play: one Play, 100 Pause and Resume pairs and one "
                 "audio.Stop stayed under 1.5 ms and 13 KB, so under about 0.015 ms a pair.",
        "evidence": "api-check runs 28 to 31 (952-4, 12-20), audio rows; run 29 with the id found once, run 31 "
                    "with each sound played, paused and stopped in one frame.",
        "build": "952-4",
    },
    {
        "subject": "Vector3:Rotate by a quaternion drops the part along the axis",
        "claim": "Turned by Quaternion.fromYawPitchRoll quarter turns: yaw sent (1,0,0) to (0,0,-1) and "
                 "(0,0,1) to (1,0,0), so yaw is about y. Pitch sent (0,0,1) to (0,-1,0) but (1,0,0), on its "
                 "own axis, to (0,0,0); roll sent (1,0,0) to (0,1,0) but (0,0,1) to (0,0,0). A vector on the "
                 "turn's axis should come back unchanged. Seen once; don't rely on Rotate for a vector that "
                 "may lie along the axis.",
        "evidence": "api-check run 29 (952-4, 12-20), Quaternion.fromYawPitchRoll answer.",
        "build": "952-4",
    },
    {
        "subject": "Grid:SetCellSize sets the columns from the width",
        "claim": "After SetColumnRows(4, 3), SetCellSize(60, 30) on a 300 wide grid laid 12 labels in 5 "
                 "columns (label 5 at 240,10); at 240 wide, a frame later, 4 columns (label 5 at 0,40). The "
                 "column count from SetColumnRows is not kept once a cell size is set. Moving the cells "
                 "with SetCellSize is about 0.003 ms against 0.013 ms and 0.8 KB for 12 SetPos calls.",
        "evidence": "api-check run 29 (952-4, 12-20), answer and ways rows.",
        "build": "952-4",
    },
    {
        "subject": "Run 29 finds: points, rects, finders, db",
        "claim": "100 Vector2.new and reads cost 0.088 ms and 14 KB against 0.003 ms and none for two Lua "
                 "numbers; 100 client Rects made, tested and moved 0.50 ms and 94 KB against 0.16 ms and 41 "
                 "KB in Lua. LocList.ByDistance(c, r, true) found 0, 10 and 35 locs at 0, 5 and 10 tiles, 63 "
                 "at 10 with sameLevel false. ByParentConfig found the same count given the entity's "
                 "parentConfig (its config where it has none) or its own config. DB column types come back as lists: a string column [36], a four "
                 "value column [0 0 0 0]. A string where a column or op index goes raises a type error.",
        "evidence": "api-check run 29 (952-4, 12-20), all rows.",
        "build": "952-4",
    },
    {
        "subject": "Layout calls that throw or reshape",
        "claim": "Grid:SetColumnRows with 0 and SetCellSize with a negative size throw. "
                 "Component:UnsubscribeAll on a hook type never subscribed throws. SetAspectRatio(16, 9, "
                 "SCALE_WIDTH) on a 100 by 90 part made it 160 by 90 a frame later: the width follows the "
                 "height. A 0 height ratio is taken quietly. RadioGroup:Add of an id already there returns "
                 "false. NPCCustomisation:SetModelSlot at slot 12 or a negative slot returns false, as do recolour and "
                 "rematerial at slot 16.",
        "evidence": "api-check run 27 (952-4, 12-19), answer and refuse rows.",
        "build": "952-4",
    },
    {
        "subject": "GetOpCursor out of range differs by type",
        "claim": "NPC:GetOpCursor(0) and (99) return an object; Loc:GetOpCursor(99) and Obj ground and "
                 "interface op 99 return nil. ObjStackEntity:GetEntry(0, 99 or -1) returns nil and the "
                 "client prints an error, -1 shown as 4294967295.",
        "evidence": "api-check run 21 (952-4, 12-19), refuse rows.",
        "build": "952-4",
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
