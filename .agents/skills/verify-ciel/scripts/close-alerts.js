const owner = "CoreServicesUIAgent";
const message = "The file can't be found.";
const windowsOf = (process) => {
    try {
        return process.windows();
    } catch {
        return [];
    }
};
const saysNotFound = (window) => {
    try {
        return window.staticTexts.value().some((text) => String(text).trim().replaceAll("’", "'") === message);
    } catch {
        return false;
    }
};
const alertsOf = (process) => windowsOf(process).filter(saysNotFound);
const clicked = (window) => {
    try {
        window.buttons.byName("OK").click();
        return true;
    } catch {
        return false;
    }
};
function run() {
    const lines = [];
    for (const process of Application("System Events").processes().filter((process) => process.name() === owner)) {
        const alerts = alertsOf(process);
        if (alerts.length === 0) continue;
        if (!alerts.every(clicked)) {
            lines.push("open " + owner + ": the alert has no OK button");
            continue;
        }
        let left = alertsOf(process).length;
        for (let tries = 0; left > 0 && tries < 20; tries++) {
            delay(0.1);
            left = alertsOf(process).length;
        }
        lines.push(left === 0 ? "closed " + owner : "open " + owner + ": the alert stayed 2 s after OK");
    }
    return lines.join("\n");
}
