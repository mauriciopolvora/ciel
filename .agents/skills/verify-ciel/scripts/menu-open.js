ObjC.import("CoreGraphics");
const onScreenOnly = 1;
const popUpMenuLayer = 101;
// WARNING: the accessibility tree lists the menu of a status item also while it is closed, so the menu counts as open only when the copy shows a window at the popup menu layer.
function run(argv) {
  const pid = Number(argv[0]);
  const windows = ObjC.deepUnwrap(
    ObjC.castRefToObject($.CGWindowListCopyWindowInfo(onScreenOnly, 0)),
  );
  if (!Array.isArray(windows)) throw new Error("cannot read the window list");
  return windows.some(
    (window) => window.kCGWindowOwnerPID === pid && window.kCGWindowLayer >= popUpMenuLayer,
  )
    ? "open"
    : "closed";
}
