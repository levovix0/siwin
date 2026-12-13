import ../any/clipboards
import ./[bindings, stepping]

type
  UIPasteboard = ptr object of NSObject
  ClipboardUIKit* = ref object of Clipboard

proc generalPasteboard(cls: typedesc[UIPasteboard]): UIPasteboard {.objc.}
proc hasStrings(board: UIPasteboard): bool {.objc.}
proc plainText(board: UIPasteboard): NSString {.objc: "string".}
proc setString(board: UIPasteboard, text: NSString) {.objc: "setString:".}

proc updateAvailability(clipboard: ClipboardUIKit, available: bool) =
  if available:
    clipboard.availableKinds = {ClipboardContentKind.text, ClipboardContentKind.other}
    clipboard.availableMimeTypes = @["text/plain"]
  else:
    clipboard.availableKinds = {}
    clipboard.availableMimeTypes = @[]

proc refresh*(clipboard: ClipboardUIKit) =
  # Inspect available types without reading another app's pasteboard contents.
  var available: bool
  withUIKit:
    available = UIPasteboard.generalPasteboard().hasStrings()
  clipboard.updateAvailability(available)

method content(
    clipboard: ClipboardUIKit, kind: ClipboardContentKind, mimeType: string
): ClipboardContent =
  if kind == ClipboardContentKind.files:
    return ClipboardContent(kind: ClipboardContentKind.files)
  if kind == ClipboardContentKind.other and mimeType != "text/plain":
    return ClipboardContent(kind: ClipboardContentKind.other, mimeType: mimeType)

  var value: NSString
  withUIKit:
    let board = UIPasteboard.generalPasteboard()
    if board.hasStrings():
      value = board.plainText()
  clipboard.updateAvailability(not value.isNil)
  let text =
    if value.isNil:
      ""
    else:
      $value
  if kind == ClipboardContentKind.text:
    result = ClipboardContent(kind: ClipboardContentKind.text, text: text)
  else:
    result =
      ClipboardContent(kind: ClipboardContentKind.other, mimeType: mimeType, data: text)

method `content=`(clipboard: ClipboardUIKit, content: ClipboardConvertableContent) =
  for item in content.converters:
    if item.kind == ClipboardContentKind.text or
        (item.kind == ClipboardContentKind.other and item.mimeType == "text/plain"):
      let value = item.f(content.data, item.kind, item.mimeType)
      let text = if value.kind == ClipboardContentKind.text: value.text else: value.data
      var available: bool
      withUIKit:
        let board = UIPasteboard.generalPasteboard()
        board.setString(text)
        available = board.hasStrings()
      clipboard.updateAvailability(available)
      return
