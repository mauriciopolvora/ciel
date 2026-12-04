ObjC.import("CoreGraphics");
const mouseMoved = 5;
const leftDown = 1;
const leftUp = 2;
const leftButton = 0;
const hidTap = 0;
function run(argv) {
    const point = $.CGPointMake(Number(argv[0]), Number(argv[1]));
    for (const type of [mouseMoved, leftDown, leftUp]) {
        $.CGEventPost(hidTap, $.CGEventCreateMouseEvent(null, type, point, leftButton));
        delay(0.05);
    }
    return "clicked";
}
