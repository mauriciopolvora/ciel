ObjC.import("AppKit");
const near = (a, b) => Math.abs(a - b) <= 3;
const edge = (origin, length, unit) => Math.round(origin + unit * length);
function run(argv) {
    const [appName, windowName, expected] = argv;
    const windows = Application("System Events").processes.byName(appName).windows.whose({ name: windowName });
    if (windows.length === 0) throw new Error(appName + " has no window named " + windowName);
    const [x, y] = windows[0].position();
    const [width, height] = windows[0].size();
    const nsScreens = $.NSScreen.screens;
    const primaryHeight = nsScreens.objectAtIndex(0).frame.size.height;
    const topLeft = (rect) => ({
        x: rect.origin.x,
        y: primaryHeight - (rect.origin.y + rect.size.height),
        width: rect.size.width,
        height: rect.size.height,
    });
    const screens = [];
    for (let index = 0; index < nsScreens.count; index++) {
        const screen = nsScreens.objectAtIndex(index);
        screens.push({ full: topLeft(screen.frame), visible: topLeft(screen.visibleFrame) });
    }
    screens.sort((a, b) => (a.full.x === b.full.x ? a.full.y - b.full.y : a.full.x - b.full.x));
    const overlap = (frame) =>
        Math.max(0, Math.min(x + width, frame.x + frame.width) - Math.max(x, frame.x)) *
        Math.max(0, Math.min(y + height, frame.y + frame.height) - Math.max(y, frame.y));
    const distance = (frame) =>
        Math.hypot(x + width / 2 - (frame.x + frame.width / 2), y + height / 2 - (frame.y + frame.height / 2));
    let best = 0;
    for (let index = 1; index < screens.length; index++) {
        const area = overlap(screens[index].full);
        const bestArea = overlap(screens[best].full);
        if (area > bestArea || (area === bestArea && distance(screens[index].full) < distance(screens[best].full))) best = index;
    }
    const compare = expected === undefined ? best : Number(expected);
    if (!(compare >= 0 && compare < screens.length)) throw new Error("no screen with index " + expected);
    const visible = screens[compare].visible;
    const layouts = {
        "left-half": [0, 0, 0.5, 1],
        "right-half": [0.5, 0, 0.5, 1],
        "first-three-fourths": [0, 0, 0.75, 1],
        "last-three-fourths": [0.25, 0, 0.75, 1],
        "center-three-fourths": [0.125, 0, 0.75, 1],
        maximized: [0, 0, 1, 1],
        "almost-maximized": [0.05, 0.05, 0.9, 0.9],
        "top-half": [0, 0, 1, 0.5],
        "bottom-half": [0, 0.5, 1, 0.5],
        "top-left": [0, 0, 0.5, 0.5],
        "top-right": [0.5, 0, 0.5, 0.5],
        "bottom-left": [0, 0.5, 0.5, 0.5],
        "bottom-right": [0.5, 0.5, 0.5, 0.5],
    };
    const fits = ([unitX, unitY, unitWidth, unitHeight]) => {
        const left = edge(visible.x, visible.width, unitX);
        const top = edge(visible.y, visible.height, unitY);
        return (
            best === compare &&
            near(x, left) &&
            near(y, top) &&
            near(width, edge(visible.x, visible.width, unitX + unitWidth) - left) &&
            near(height, edge(visible.y, visible.height, unitY + unitHeight) - top)
        );
    };
    const layout = Object.keys(layouts).find((name) => fits(layouts[name])) ?? "none";
    const centered =
        best === compare &&
        near(x + width / 2, visible.x + visible.width / 2) &&
        near(y + height / 2, visible.y + visible.height / 2);
    return [
        "window " + [x, y, width, height].join(" "),
        "screen " + best,
        "visible " + [visible.x, visible.y, visible.width, visible.height].join(" "),
        "layout " + layout,
        "centered " + (centered ? "yes" : "no"),
    ].join("\n");
}
