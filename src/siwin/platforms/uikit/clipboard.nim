import ../any/clipboards
import ./[bindings, stepping]

type
  UIPasteboard = ptr object of NSObject
  ClipboardUIKit* = ref object of Clipboard

proc generalPasteboard(cls: typedesc[UIPasteboard]): UIPasteboard {.objc.}
proc hasStrings(board: UIPasteboard): bool {.objc.}
proc plainText(board: UIPasteboard): NSString {.objc: "string".}
proc setString(board: UIPasteboard, text: NSString) {.objc: "setString:".}

proc refresh*(clipboard: ClipboardUIKit) =
  # Inspect available types without reading another app's pasteboard contents.
  var available: bool
  withUIKit:
    available = UIPasteboard.generalPasteboard().hasStrings()
  if available:
    clipboard.availableKinds = {ClipboardContentKind.text, ClipboardContentKind.other}
    clipboard.availableMimeTypes = @["text/plain"]
  else:
    clipboard.availableKinds = {}
    clipboard.availableMimeTypes = @[]

method content(
    clipboard: ClipboardUIKit, kind: ClipboardContentKind, mimeType: string
): ClipboardContent =
  clipboard.refresh()
  case kind
  of ClipboardContentKind.files:
    result = ClipboardContent(kind: ClipboardContentKind.files)
  of ClipboardContentKind.other, ClipboardContentKind.text:
    let plain = kind == ClipboardContentKind.text or mimeType == "text/plain"
    var text: string
    if plain and ClipboardContentKind.text in clipboard.availableKinds:
      var value: NSString
      withUIKit:
        value = UIPasteboard.generalPasteboard().plainText()
      if not value.isNil:
        text = $value
    if kind == ClipboardContentKind.text:
      result = ClipboardContent(kind: ClipboardContentKind.text, text: text)
    else:
      result = ClipboardContent(
        kind: ClipboardContentKind.other, mimeType: mimeType, data: text
      )

method `content=`(clipboard: ClipboardUIKit, content: ClipboardConvertableContent) =
  for item in content.converters:
    if item.kind == ClipboardContentKind.text or
        (item.kind == ClipboardContentKind.other and item.mimeType == "text/plain"):
      let value = item.f(content.data, item.kind, item.mimeType)
      let text = if value.kind == ClipboardContentKind.text: value.text else: value.data
      withUIKit:
        UIPasteboard.generalPasteboard().setString(text)
      clipboard.refresh()
      return
