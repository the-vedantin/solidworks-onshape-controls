#Requires AutoHotkey v2.0
#SingleInstance Force

; ============================================================================
;  Onshape Controls for SolidWorks -- MOUSE + PAN KEYS ONLY
;
;  Right-drag          = rotate
;  Middle-drag         = pan
;  Ctrl+Shift+arrows   = pan (translated to SolidWorks' Ctrl+arrows)
;
;  DESIGN RULE: this script must NEVER bind a bare letter key.
;     All sketch, feature and view shortcuts (C, R, G, D, M, X, Q, T, U, N and
;     Shift+E/W/F/S/H, Shift+1..7) are installed as NATIVE SolidWorks
;     shortcuts by Install.ps1. SolidWorks itself knows not to fire those
;     while you type; an AutoHotkey layer cannot reliably tell "typing a part
;     name" from "pressing a tool key".
;
;  This script handles only what SolidWorks cannot remap natively:
;     * Right-drag  = rotate   (SolidWorks hard-codes middle-drag for this)
;     * Middle-drag = pan
;     * Ctrl+Shift+arrows = pan, gated to the 3D viewport only.
;
;  Focus gate: the SolidWorks graphics viewport is an MFC view window whose
;  class is AfxFrameOrView<version>u (140u on 2026). We whitelist that class
;  family. Anything else -- tree rename box, search field, dimension input,
;  PropertyManager -- gets every key untouched.
; ============================================================================

Persistent
InstallMouseHook
SetMouseDelay -1
SetKeyDelay -1, -1
CoordMode "Mouse", "Screen"

; ---------------------------------------------------------------- mouse
#HotIf WinActive("ahk_exe SLDWORKS.exe")
$*RButton::SolidWorksRightButton()
$*MButton::SolidWorksMiddleButton()
#HotIf

; ---------------------------------------------------------------- pan keys
#HotIf WinActive("ahk_exe SLDWORKS.exe") && GraphicsFocused()
^+Left::Send  "^{Left}"
^+Right::Send "^{Right}"
^+Up::Send    "^{Up}"
^+Down::Send  "^{Down}"
#HotIf

; ============================================================================
; Implementation
; ============================================================================

; True only when the focused control is the SolidWorks 3D graphics view.
; NOTE: in AutoHotkey v2 ControlGetFocus() returns an HWND (a number), NOT a
; ClassNN string as in v1. The class must be looked up separately -- the old
; v1-style regex test silently never matched, which is what made every letter
; key fire inside rename and search fields.
GraphicsFocused() {
    try {
        hwnd := ControlGetFocus("A")
        if !hwnd
            return false
        ; Prefix test, so the MFC version suffix (140u, 142u, ...) does not have
        ; to match the build this was written against.
        return InStr(WinGetClass("ahk_id " . hwnd), "AfxFrameOrView") = 1
    } catch {
        return false
    }
}

SolidWorksRightButton() {
    MouseGetPos &startX, &startY
    dragged := false

    while GetKeyState("RButton", "P") {
        MouseGetPos &x, &y
        if (!dragged && (Abs(x - startX) >= 4 || Abs(y - startY) >= 4)) {
            dragged := true
            Send "{Blind}{MButton down}"
        }
        Sleep 8
    }

    if (dragged)
        Send "{Blind}{MButton up}"
    else
        Click "Right"
}

SolidWorksMiddleButton() {
    addedCtrl := !GetKeyState("Ctrl", "P")

    if (addedCtrl)
        Send "{Ctrl down}"

    Send "{Blind}{MButton down}"
    KeyWait "MButton"
    Send "{Blind}{MButton up}"

    if (addedCtrl)
        Send "{Ctrl up}"
}
