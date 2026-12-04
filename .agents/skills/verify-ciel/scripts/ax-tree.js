let failed = false;
const read = (element, property) => {
    try {
        const value = element[property]();
        return value === null || value === undefined ? "" : String(value);
    } catch {
        // WARNING: a label that fails to read looks like a label that is gone, so wait-gone could pass on a window that is still open. Mark the read as not complete.
        if (property !== "value") failed = true;
        return "";
    }
};
function run(argv) {
    const pid = Number(argv[0]);
    const processes = Application("System Events").processes.whose({ unixId: pid });
    if (processes.length === 0) throw new Error("no process with pid " + pid);
    const lines = [];
    const walk = (element, depth) => {
        const fields = [read(element, "role") || "?"];
        for (const property of ["title", "description", "value"]) {
            const value = read(element, property);
            if (value && value !== "missing value") fields.push(property + '="' + value.replaceAll("\n", " ") + '"');
        }
        lines.push("  ".repeat(depth) + fields.join(" "));
        // WARNING: uiElements() names each child by its title, so 18 buttons titled "Set shortcut" all read as the first one. Read each child by its index.
        let count = 0;
        try {
            count = element.uiElements.length;
        } catch {
            lines.push("  ".repeat(depth + 1) + "AXReadError");
        }
        for (let index = 0; index < count; index++) walk(element.uiElements[index], depth + 1);
    };
    for (const window of processes[0].windows()) walk(window, 0);
    if (failed) lines.push("AXReadError");
    return lines.join("\n");
}
