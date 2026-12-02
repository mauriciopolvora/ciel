const windowsOf = (process) => {
    try {
        return process.windows();
    } catch {
        return [];
    }
};
const saysNotFound = (window) => {
    try {
        return window.staticTexts.value().some((text) => String(text).includes("be found"));
    } catch {
        return false;
    }
};
function run() {
    const closed = [];
    for (const process of Application("System Events").processes()) {
        for (const window of windowsOf(process).filter(saysNotFound)) {
            try {
                window.buttons.byName("OK").click();
                closed.push(process.name());
            } catch {
                closed.push(process.name() + " (no OK button)");
            }
        }
    }
    return closed.join(", ");
}
