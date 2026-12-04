ObjC.import("ApplicationServices");
ObjC.import("CoreGraphics");
const mouseMoved = 5;
const leftDown = 1;
const leftUp = 2;
const leftButton = 0;
const hidTap = 0;
function ownerAt(x, y) {
  const element = Ref();
  const owner = Ref();
  const status = $.AXUIElementCopyElementAtPosition($.AXUIElementCreateSystemWide(), x, y, element);
  if (status !== 0)
    throw new Error(
      "the accessibility hit test at " + x + "," + y + " failed with error " + status,
    );
  if ($.AXUIElementGetPid(element[0], owner) !== 0)
    throw new Error("cannot read the app of the element at " + x + "," + y);
  return owner[0];
}
function run(argv) {
  const pid = Number(argv[0]);
  const x = Number(argv[1]);
  const y = Number(argv[2]);
  const point = $.CGPointMake(x, y);
  $.CGEventPost(hidTap, $.CGEventCreateMouseEvent(null, mouseMoved, point, leftButton));
  delay(0.05);
  // WARNING: the click is global. Post it only when the accessibility hit test at the point, read after the move and right before the press, gives the copy, so a moved or covered launcher never sends it to another app. The window list cannot tell: the Dock owns a click-through window above the launcher.
  const owner = ownerAt(x, y);
  if (owner !== pid)
    throw new Error(
      "the element at " + x + "," + y + " belongs to pid " + owner + ", not to Ciel pid " + pid,
    );
  $.CGEventPost(hidTap, $.CGEventCreateMouseEvent(null, leftDown, point, leftButton));
  $.CGEventPost(hidTap, $.CGEventCreateMouseEvent(null, leftUp, point, leftButton));
  return "clicked";
}
