const owner = "CoreServicesUIAgent";
const windowsOf = (process) => {
    try {
        return process.windows();
    } catch {
        return [];
    }
};
const saysNotFound = (window) => {
    try {
        return window.staticTexts.value().some((text) => /can[’']t be found/.test(String(text)));
    } catch {
        return false;
    }
};
function run() {
    const closed = [];
    for (const process of Application("System Events").processes().filter((process) => process.name() === owner)) {
        for (const window of windowsOf(process).filter(saysNotFound)) {
            try {
                window.buttons.byName("OK").click();
                closed.push(owner);
            } catch {
                closed.push(owner + " (no OK button)");
            }
        }
    }
    return closed.join(", ");
}
