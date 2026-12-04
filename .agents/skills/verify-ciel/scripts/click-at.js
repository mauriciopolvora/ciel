ObjC.import("CoreGraphics");
const onScreenOnly = 1;
const mouseMoved = 5;
const leftDown = 1;
const leftUp = 2;
const leftButton = 0;
const hidTap = 0;
function frontOwner(x, y) {
    const windows = ObjC.deepUnwrap(ObjC.castRefToObject($.CGWindowListCopyWindowInfo(onScreenOnly, 0)));
    return windows.find((window) => {
        const box = window.kCGWindowBounds;
        return window.kCGWindowAlpha > 0 && x >= box.X && x < box.X + box.Width && y >= box.Y && y < box.Y + box.Height;
    });
}
function run(argv) {
    const pid = Number(argv[0]);
    const x = Number(argv[1]);
    const y = Number(argv[2]);
    const point = $.CGPointMake(x, y);
    $.CGEventPost(hidTap, $.CGEventCreateMouseEvent(null, mouseMoved, point, leftButton));
    delay(0.05);
    // WARNING: the click is global. Post it only when the front window at the point belongs to the copy, read after the move and right before the press, so a moved or covered launcher never sends it to another app.
    const front = frontOwner(x, y);
    if (!front || front.kCGWindowOwnerPID !== pid) {
        throw new Error("the front window at " + x + "," + y + " belongs to " + (front ? front.kCGWindowOwnerName + " (pid " + front.kCGWindowOwnerPID + ")" : "no app") + ", not to Ciel pid " + pid);
    }
    $.CGEventPost(hidTap, $.CGEventCreateMouseEvent(null, leftDown, point, leftButton));
    $.CGEventPost(hidTap, $.CGEventCreateMouseEvent(null, leftUp, point, leftButton));
    return "clicked";
}
