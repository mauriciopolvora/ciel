function rnd() {
    state = (state * 16807) % 2147483647
    return state / 2147483647
}
function ri(n) { return int(rnd() * n) }
function between(lo, hi) { return lo + ri(hi - lo + 1) }
function count(base, v) {
    v = int(base * scale + 0.5)
    return v < 1 ? 1 : v
}
function near(day, spread, v) {
    v = day + ri(2 * spread + 1) - spread
    return v < 0 ? 0 : (v >= days ? days - 1 : v)
}
function stamp(day) { return ymd[day] sprintf("%02d%02d", 8 + day % 11, (day * 37) % 60) }
function hex(n, s) {
    s = ""
    while (n-- > 0) s = s substr("0123456789abcdef", 1 + ri(16), 1)
    return s
}
function ensure(path, day) {
    if (path == "" || path in seen) return
    if (match(path, /\/[^\/]*$/)) ensure(substr(path, 1, RSTART - 1), day)
    seen[path] = 1
    print "D\t" stamp(day) "\t" path
}
function file(path, day) {
    if (path in seen) return 0
    if (match(path, /\/[^\/]*$/)) ensure(substr(path, 1, RSTART - 1), day)
    seen[path] = 1
    print "F\t" stamp(day) "\t" path
    return 1
}
function pick(list, n) { return list[1 + ri(n)] }

function project(base, start, i, n, v) {
    file(base "/Brief.docx", start)
    file(base "/Contract.pdf", near(start + 3, 2))
    file(base "/Statement of Work.pdf", near(start + 4, 2))
    file(base "/Timeline.xlsx", near(start + 6, 4))
    file(base "/Budget.xlsx", near(start + 6, 4))
    file(base "/Moodboard.key", near(start + 10, 5))
    file(base "/Copy Deck.docx", near(start + 20, 10))
    n = between(1, 5)
    for (v = 1; v <= n; v++) file(base "/Proposal v" v ".docx", near(start + v * 2, 1))
    n = between(5, 15)
    for (i = 1; i <= n; i++) {
        v = near(start + i * 5, 2)
        file(base "/Meeting Notes " dash[v] ".md", v)
    }
    n = between(1, 4)
    for (i = 1; i <= n; i++) file(base "/Feedback Round " i ".pdf", near(start + 15 + i * 7, 2))
    n = between(1, 6)
    for (v = 1; v <= n; v++) file(base "/Wireframes v" v ".fig", near(start + 8 + v * 3, 2))
    n = between(10, 30)
    for (i = 1; i <= n; i++) file(base "/Assets/" (ri(3) ? "Photo " : "Logo ") i (ri(2) ? ".jpg" : ".png"), near(start + 12, 8))
    n = between(5, 15)
    for (i = 1; i <= n; i++) file(base "/Exports/" (ri(2) ? "Final v" : "Preview ") i (ri(2) ? ".pdf" : ".png"), near(start + 40, 15))
}

function jsrepo(name, i, n, day, base, v, w, objects) {
    base = "Developer/" name
    day = ri(days - 200)
    file(base "/README.md", day)
    file(base "/package.json", day)
    file(base "/tsconfig.json", day)
    file(base "/Dockerfile", near(day + 30, 10))
    file(base "/CHANGELOG.md", near(day + 150, 40))
    file(base "/Makefile", near(day + 20, 10))
    file(base "/LICENSE", day)
    file(base "/.gitignore", day)
    file(base "/.env.example", near(day + 10, 5))
    file(base "/package-lock.json", near(day + 150, 40))
    n = between(30, 60)
    for (i = 1; i <= n; i++) file(base "/src/components/" pick(prefixes, nprefixes) pick(suffixes, nsuffixes) ".tsx", near(day + 100, 90))
    n = between(20, 40)
    for (i = 1; i <= n; i++) {
        v = pick(libs, nlibs) pick(libends, nlibends)
        if (file(base "/src/lib/" v ".ts", near(day + 100, 90)) && ri(2)) file(base "/tests/" v ".test.ts", near(day + 120, 80))
    }
    n = between(10, 25)
    for (i = 1; i <= n; i++) file(base "/src/routes/" pick(routes, nroutes) "/" (ri(3) ? "page" : "layout") ".tsx", near(day + 100, 90))
    n = between(5, 12)
    for (i = 1; i <= n; i++) file(base "/src/styles/" pick(libs, nlibs) ".css", near(day + 80, 60))
    n = between(3, 10)
    for (i = 1; i <= n; i++) file(base "/docs/" pick(docs, ndocs) ".md", near(day + 120, 80))
    n = between(5, 20)
    for (i = 1; i <= n; i++) file(base "/public/" pick(images, nimages) (ri(2) ? ".svg" : ".png"), near(day + 60, 50))
    n = between(3, 8)
    for (i = 1; i <= n; i++) file(base "/scripts/" pick(libs, nlibs) ".sh", near(day + 60, 50))
    file(base "/.git/HEAD", day)
    file(base "/.git/config", day)
    file(base "/.git/description", day)
    file(base "/.git/index", near(day + 160, 30))
    file(base "/.git/refs/heads/main", near(day + 160, 30))
    file(base "/.git/logs/HEAD", near(day + 160, 30))
    for (i = 1; i <= nhooks; i++) file(base "/.git/hooks/" hooks[i] ".sample", day)
    objects = between(600, 1200)
    for (i = 1; i <= objects; i++) file(base "/.git/objects/" hex(2) "/" hex(38), near(day + 100, 100))
    file(base "/.git/objects/pack/pack-" (w = hex(40)) ".pack", near(day + 60, 20))
    file(base "/.git/objects/pack/pack-" w ".idx", near(day + 60, 20))
    print "R\t" stamp(day) "\t" base
}

BEGIN {
    state = 20261201
    split("31 28 31 30 31 30 31 31 30 31 30 31", mdays, " ")
    nmonths = split("January February March April May June July August September October November December", monthname, " ")
    y = 2023; m = 12; d = 1; days = 1095
    for (i = 0; i < days; i++) {
        ymd[i] = sprintf("%04d%02d%02d", y, m, d)
        dash[i] = sprintf("%04d-%02d-%02d", y, m, d)
        key = sprintf("%04d %02d", y, m)
        if (!(key in mstart)) { mstart[key] = i; mkeys[++nkeys] = key }
        mlen[key]++
        leap = (y % 4 == 0) && m == 2
        if (++d > mdays[m] + leap) { d = 1; if (++m > 12) { m = 1; y++ } }
    }

    nclients = split("Acme Corp|Northwind|Globex|Initech|Umbrella Health|Stark Studio|Wayne Foundation|Hooli|Pied Piper|Vandelay Imports|Soylent Foods|Blue Harbor|Oceanic Air|Brightline Dental|Juniper Labs|Copperleaf|Maple & Rye|Tidewater Realty|Orbit Fitness|Lumen Coffee|Fjord Analytics|Kestrel Bikes|Sunday Bakery|Atlas Logistics|Redwood Legal|Nimbus Cloud|Harbor Yoga|Quill Books|Saffron Kitchen|Everest Outdoor|Cobalt Systems|Pinecone Kids|Riverside Clinic|Mosaic Arts|Granite Builders|Helios Solar|Willow Spa|Ember Games|Lighthouse School|Café Lumière", clients, "|")
    nkinds = split("Website Redesign|Brand Refresh|Q4 Campaign|Mobile App|Annual Report|Onboarding Flow|Pitch Deck|Product Launch|SEO Audit|Packaging", kinds, "|")
    nvendors = split("Amazon|Apple|Uber|Lyft|Delta|Airbnb|Whole Foods|Home Depot|IKEA|Staples|Adobe|Figma|GitHub|DigitalOcean|Notion|Spotify|Netflix|Shell|Starbucks|Best Buy", vendors, "|")
    nbanks = split("Chase|Wells Fargo|Ally|American Express", banks, "|")
    ntopics = split("Standup|1-1 with Sam|Retro|Planning|Ideas|Reading Notes|Journal|Interview Notes|Design Review|Weekly Review", topics, "|")
    nadjs = split("Quiet|Small|Better|Honest|Slow|Simple|Hidden|Last|Second|Open|Plain|Short", adjs, "|")
    nnouns = split("Tools|Habits|Interfaces|Mornings|Systems|Teams|Cities|Notebooks|Launches|Mistakes|Gardens|Maps", nouns, "|")
    nplaces = split("Lisbon|Porto|Kyoto|Tokyo|Iceland|Barcelona|Mexico City|Yosemite|Paris|Berlin|Copenhagen|New York|Montreal|Lake Tahoe|Big Sur|Amsterdam|Seoul|Rome|Vancouver|Cape Town", places, "|")
    nartists = split("Bonobo|Khruangbin|Nils Frahm|Radiohead|Fleetwood Mac|Tame Impala|Little Simz|Hiatus Kaiyote|Rosalía|Jon Hopkins|Big Thief|Floating Points|Sault|Caribou|Mitski|Kokoroko|Arca|Mdou Moctar|Weyes Blood|Four Tet", artists, "|")
    nalbums = split("Live Sessions|Night Drive|Early Works|Fragments|Midnight|Blue Hour|Second Light|Deluxe Edition|Field Recordings|Morning", albums, "|")
    ntracks = split("Intro|Weightless|Northern Lights|Signal|Drift|Glass|Undertow|Low Tide|Afterglow|Heatwave|Coastline|Static|Fever Dream|Outro", tracks, "|")
    ninstallers = split("Zoom.pkg|Slack-4.41.105.dmg|Figma-125.3.6.dmg|VSCode-darwin-universal.zip|Docker.dmg|GoogleChrome.dmg|Firefox 133.0.dmg|Spotify.dmg|Notion-4.2.0.dmg|Raycast.dmg|OBS-Studio-31.0.dmg|1Password.zip|Discord.dmg|Postman-osx-arm64.zip|Rectangle0.85.dmg|iTerm2-3_5_10.zip|TablePlus.dmg|Arc-latest.dmg|Obsidian-1.7.7.dmg|Steam.dmg", installers, "|")
    nprefixes = split("User|Invoice|Order|Account|Search|Settings|Profile|Payment|Report|Chart|Nav|Date|File|Team|Project|Billing|Login|Signup|Dashboard|Notification", prefixes, "|")
    nsuffixes = split("Card|List|Table|Form|Modal|Panel|Header|Footer|Button|Menu|Row|Badge|Picker|View|Dialog", suffixes, "|")
    nlibs = split("format|parse|fetch|cache|auth|date|money|invoice|user|session|router|logger|config|storage|queue|retry|validate|search|export|import", libs, "|")
    nlibends = split("|-utils|-client|-helpers|-store|-schema", libends, "|")
    nroutes = split("home|settings|billing|invoices|orders|reports|team|login|signup|profile|search|admin|api|onboarding|help", routes, "|")
    ndocs = split("architecture|deploy|contributing|setup|api|testing|release|security|roadmap|faq", docs, "|")
    nimages = split("logo|favicon|hero|avatar|og-image|icon-192|icon-512|empty-state|banner|pattern", images, "|")
    nhooks = split("applypatch-msg|commit-msg|fsmonitor-watchman|post-update|pre-applypatch|pre-commit|pre-merge-commit|pre-push|pre-rebase|pre-receive|prepare-commit-msg|push-to-checkout|update", hooks, "|")
    nrepos = split("acme-dashboard|invoice-parser|pixel-garden|lumen-site|harbor-api|ember-engine|quill-editor|nimbus-cli|kestrel-ui|atlas-shipping|saffron-menu|orbit-tracker|fjord-charts|mosaic-gallery|granite-auth|helios-monitor|willow-booking|tidewater-crm|juniper-notes|copperleaf-store", repos, "|")
    nbundles = split("com.apple.Safari|com.spotify.client|com.microsoft.VSCode.ShipIt|com.tinyspeck.slackmacgap|com.google.Chrome|com.figma.Desktop|com.apple.helpd|com.apple.nsurlsessiond|Homebrew|com.raycast.macos|com.hnc.Discord|com.apple.Music", bundles, "|")
    nspots = split("User/globalStorage|IndexedDB|Local Storage/leveldb|Cache/Cache_Data|logs", spots, "|")
    ntools = split("puppeteer|huggingface|typescript|ms-playwright|pre-commit|bun", tools, "|")
    nparts = split("deps|build|incremental|.fingerprint", parts, "|")
    nappexts = split("json|ldb|log|db", appexts, "|")
    ncloudexts = split("pdf|pages|numbers|key|jpg|txt", cloudexts, "|")
    ndocexts = split("pdf|docx|xlsx|key|png|zip", docexts, "|")
    nareas = split("Medical|Car|House|Travel|Pets|School|Insurance", areas, "|")
    nthings = split("Lab Results|Appointment|Bill|Policy|Registration|Quote|Itinerary|Booking|Report Card|Warranty|Manual|Estimate", things, "|")
    nfolders = split("Recipes|Shared|Archive|House|Scans|Keynote|Pages|Numbers", folders, "|")
    napps = split("Code|Slack|discord|Figma|Notion|Spotify|obsidian|Raycast|Arc|zoom.us", apps, "|")

    file("Documents/Resume - Alex Morgan.pdf", 900)
    file("Documents/Résumé 2024.pdf", 200)
    file("Documents/Personal/House/Lease Agreement.pdf", 30)
    file("Documents/Personal/Travel/Passport Scan.pdf", 120)
    file("Documents/Personal/Medical/Insurance Card.pdf", 400)
    file("Documents/Personal/Pets/Vet Records Biscuit.pdf", 610)
    file("Desktop/todo.md", days - 1)
    file("Desktop/README.txt", days - 3)
    file("Downloads/README.md", days - 8)

    n = count(400)
    for (i = 1; i <= n; i++) {
        v = ri(days)
        file(sprintf("Desktop/Screenshot %s at %d.%02d.%02d.png", dash[v], 8 + ri(12), ri(60), ri(60)), v)
    }
    n = count(120)
    for (i = 1; i <= n; i++) file("Desktop/" pick(adjs, nadjs) " " pick(nouns, nnouns) (ri(2) ? ".txt" : ".md"), ri(days))
    n = count(300)
    for (i = 1; i <= n; i++) {
        v = ri(400)
        file(sprintf("Desktop/Old Desktop 2024/Screen Recording %s at %d.%02d.%02d.mov", dash[v], 8 + ri(12), ri(60), ri(60)), v)
    }

    for (c = 1; c <= nclients * scale; c++) {
        client = clients[1 + (c - 1) % nclients] (c > nclients ? " " int((c - 1) / nclients + 1) : "")
        n = between(2, 6)
        for (p = 1; p <= n; p++) {
            start = ri(days - 60)
            project("Documents/Clients/" client "/" substr(ymd[start], 1, 4) " " pick(kinds, nkinds), start)
        }
    }
    per = count(40)
    for (k = 1; k <= nkeys; k++) {
        split(mkeys[k], ym, " ")
        for (i = 1; i <= per; i++) {
            v = mstart[mkeys[k]] + ri(mlen[mkeys[k]])
            file(sprintf("Documents/Invoices/%s/%s %s/Invoice INV-%s-%04d %s.pdf", ym[1], ym[2], monthname[ym[2] + 0], ym[1], (k - 1) * per + i, pick(clients, nclients)), v)
        }
        for (b = 1; b <= nbanks; b++) file(sprintf("Documents/Finance/Statements/%s/%s Statement %s-%s.pdf", banks[b], banks[b], ym[1], ym[2]), mstart[mkeys[k]] + mlen[mkeys[k]] - 1)
        file(sprintf("Documents/Spreadsheets/Budget %s %s.xlsx", monthname[ym[2] + 0], ym[1]), mstart[mkeys[k]])
    }
    n = count(1500)
    for (i = 1; i <= n; i++) {
        v = ri(days)
        file(sprintf("Documents/Receipts/%s/Receipt %s %s.pdf", substr(ymd[v], 1, 4), pick(vendors, nvendors), dash[v]), v)
    }
    for (y = 2023; y <= 2025; y++) {
        v = 120 + (y - 2023) * 365
        if (v >= days) v = days - 1
        file("Documents/Taxes/" y "/W-2 Globex.pdf", v)
        file("Documents/Taxes/" y "/Return " y ".pdf", v)
        file("Documents/Taxes/" y "/Deductions.xlsx", v)
        for (b = 1; b <= nbanks; b++) file("Documents/Taxes/" y "/1099-INT " banks[b] ".pdf", v)
        for (i = 1; i <= 8; i++) file("Documents/Taxes/" y "/1099-NEC " pick(clients, nclients) ".pdf", v)
        for (i = 1; i <= 20; i++) file(sprintf("Documents/Taxes/%d/Receipts/Donation %02d.pdf", y, i), v)
    }
    n = count(4500)
    for (i = 1; i <= n; i++) {
        v = ri(days)
        file(sprintf("Documents/Notes/%s/%s %s.md", substr(ymd[v], 1, 4), dash[v], pick(topics, ntopics)), v)
    }
    n = count(600)
    for (i = 1; i <= n; i++) file("Documents/Writing/" (ri(3) ? "Drafts/" : "Published/") "On " pick(adjs, nadjs) " " pick(nouns, nnouns) (ri(4) ? ".md" : ".docx"), ri(days))
    n = count(1500)
    for (i = 1; i <= n; i++) {
        v = ri(days)
        file(sprintf("Documents/Personal/%s/%s %s.pdf", pick(areas, nareas), pick(things, nthings), dash[v]), v)
    }
    n = count(12000)
    for (i = 1; i <= n; i++) {
        v = ri(500)
        file(sprintf("Documents/Archive/%s/%s/%s %s v%d.%s", substr(ymd[v], 1, 4), pick(clients, nclients), pick(kinds, nkinds), pick(nouns, nnouns), between(1, 9), pick(docexts, ndocexts)), v)
    }
    n = count(800)
    for (i = 1; i <= n; i++) {
        v = ri(days)
        file(sprintf("Documents/Scans/Scan %s at %d.%02d.pdf", dash[v], 8 + ri(12), ri(60)), v)
    }

    for (i = 1; i <= ninstallers; i++) {
        v = ri(days)
        file("Downloads/" installers[i], v)
        if (ri(2)) {
            w = installers[i]
            sub(/\.[a-z]+$/, " (1)&", w)
            file("Downloads/" w, near(v + 60, 30))
        }
    }
    n = count(5500)
    for (i = 1; i <= n; i++) {
        v = ri(days)
        k = ri(7)
        if (k == 0) w = sprintf("IMG_%04d.HEIC", between(1000, 9999))
        else if (k == 1) w = sprintf("statement_%s_%s.pdf", substr(ymd[v], 1, 4), substr(ymd[v], 5, 2))
        else if (k == 2) w = sprintf("download (%d).pdf", between(1, 40))
        else if (k == 3) w = sprintf("Untitled design (%d).png", between(1, 60))
        else if (k == 4) w = sprintf("transactions-%s.csv", substr(dash[v], 1, 7))
        else if (k == 5) w = sprintf("%s assets %s.zip", pick(clients, nclients), dash[v])
        else w = sprintf("boarding-pass-%s.pdf", dash[v])
        file("Downloads/" w, v)
    }

    n = count(40)
    for (t = 1; t <= n; t++) {
        start = ri(days - 14)
        base = "Pictures/Trips/" places[1 + (t - 1) % nplaces] " " substr(ymd[start], 1, 4)
        k = between(150, 350)
        for (i = 1; i <= k; i++) file(sprintf("%s/%s_%04d.%s", base, (ri(4) ? "IMG" : "DSC"), between(1000, 9999), (ri(4) ? "HEIC" : "JPG")), near(start + 7, 7))
    }
    n = count(1500)
    for (i = 1; i <= n; i++) {
        v = ri(days)
        file(sprintf("Pictures/Screenshots/Screenshot %s at %d.%02d.%02d.png", dash[v], 8 + ri(12), ri(60), ri(60)), v)
    }
    n = count(5000)
    for (i = 1; i <= n; i++) {
        v = ri(days)
        file(sprintf("Pictures/Family/%s/IMG_%04d.HEIC", substr(ymd[v], 1, 4), between(1000, 9999)), v)
    }
    n = count(100)
    for (i = 1; i <= n; i++) file(sprintf("Pictures/Wallpapers/%s %s %d.jpg", pick(adjs, nadjs), pick(places, nplaces), i), ri(days))
    n = count(6000)
    for (i = 1; i <= n; i++) file(sprintf("Pictures/Photos Library.photoslibrary/originals/%s/%s-%s-%s-%s-%s.heic", toupper(hex(1)), toupper(hex(8)), toupper(hex(4)), toupper(hex(4)), toupper(hex(4)), toupper(hex(12))), ri(days))
    file("Pictures/Photos Library.photoslibrary/database/Photos.sqlite", days - 1)
    file("Pictures/Photos Library.photoslibrary/database/Photos.sqlite-wal", days - 1)

    for (a = 1; a <= nartists * scale; a++) {
        artist = artists[1 + (a - 1) % nartists]
        for (b = 1; b <= 2; b++) {
            v = ri(days)
            album = albums[1 + ri(nalbums)]
            for (i = 1; i <= 11; i++) file(sprintf("Music/%s/%s/%02d %s.m4a", artist, album, i, tracks[1 + ri(ntracks)]), v)
        }
    }
    n = count(150)
    for (i = 1; i <= n; i++) {
        v = ri(days)
        file(sprintf("Movies/Screen Recording %s at %d.%02d.%02d.mov", dash[v], 8 + ri(12), ri(60), ri(60)), v)
    }

    cloud = "Library/Mobile Documents/com~apple~CloudDocs"
    n = count(2500)
    for (i = 1; i <= n; i++) {
        v = ri(days)
        file(sprintf("%s/%s/%s %s %d.%s", cloud, pick(folders, nfolders), pick(adjs, nadjs), pick(nouns, nnouns), between(1, 99), pick(cloudexts, ncloudexts)), v)
    }
    n = count(800)
    for (i = 1; i <= n; i++) {
        v = ri(days)
        file(sprintf("Library/Mobile Documents/iCloud~md~obsidian/Documents/Vault/%s %s.md", dash[v], pick(topics, ntopics)), v)
    }

    n = count(6000)
    for (i = 1; i <= n; i++) file(sprintf("Library/Caches/%s/%s/%s/%s", pick(bundles, nbundles), (ri(2) ? "Cache.db-blobs" : "fsCachedData"), hex(2), toupper(hex(32))), ri(days))
    n = count(2000)
    for (i = 1; i <= n; i++) file(sprintf("Library/Application Support/%s/%s/%s.%s", pick(apps, napps), pick(spots, nspots), hex(12), pick(appexts, nappexts)), ri(days))
    n = count(300)
    for (i = 1; i <= n; i++) file(sprintf("Library/Preferences/%s.%d.plist", pick(bundles, nbundles), i), ri(days))

    n = count(3000)
    for (i = 1; i <= n; i++) file(sprintf(".cache/%s/%s/%s", pick(tools, ntools), hex(2), hex(24)), ri(days))
    n = count(3000)
    for (i = 1; i <= n; i++) file(sprintf(".npm/_cacache/content-v2/sha512/%s/%s/%s", hex(2), hex(2), hex(124)), ri(days))
    file(".zsh_history", days - 1)
    file(".gitconfig", 10)
    file(".config/gh/config.yml", 10)
    file(".config/git/ignore", 10)
    n = count(100)
    for (i = 1; i <= n; i++) file(sprintf(".Trash/%s %s %d.pdf", pick(adjs, nadjs), pick(nouns, nnouns), i), ri(days))
    file("Applications/Notion Web.app/Contents/Info.plist", 300)
    file("Applications/Notion Web.app/Contents/MacOS/app_mode_loader", 300)
    file("Applications/Notion Web.app/Contents/Resources/app.icns", 300)

    n = count(20)
    for (r = 1; r <= n; r++) jsrepo(repos[1 + (r - 1) % nrepos] (r > nrepos ? "-" int((r - 1) / nrepos + 1) : ""))

    day = 400
    file("Developer/Lumen/README.md", day)
    file("Developer/Lumen/Lumen.xcodeproj/project.pbxproj", near(day + 200, 100))
    file("Developer/Lumen/Lumen.xcodeproj/project.xcworkspace/contents.xcworkspacedata", day)
    file("Developer/Lumen/Lumen.xcodeproj/xcuserdata/alex.xcuserdatad/xcschemes/xcschememanagement.plist", day)
    n = between(30, 50)
    for (i = 1; i <= n; i++) file("Developer/Lumen/Lumen/" pick(prefixes, nprefixes) pick(suffixes, nsuffixes) ".swift", near(day + 150, 120))
    file("Developer/Lumen/build/Lumen.app/Contents/Info.plist", near(day + 300, 10))
    file("Developer/Lumen/build/Lumen.app/Contents/MacOS/Lumen", near(day + 300, 10))
    file("Developer/Lumen/build/Lumen.app/Contents/PkgInfo", near(day + 300, 10))
    for (i = 1; i <= 40; i++) file("Developer/Lumen/build/Lumen.app/Contents/Resources/" pick(images, nimages) i ".png", near(day + 300, 10))

    day = 700
    file("Developer/ferris-cli/README.md", day)
    file("Developer/ferris-cli/Cargo.toml", day)
    file("Developer/ferris-cli/Cargo.lock", near(day + 100, 50))
    n = between(10, 20)
    for (i = 1; i <= n; i++) file("Developer/ferris-cli/src/" pick(libs, nlibs) ".rs", near(day + 100, 90))
    file("Developer/ferris-cli/target/CACHEDIR.TAG", day)
    n = count(2000)
    for (i = 1; i <= n; i++) file(sprintf("Developer/ferris-cli/target/debug/%s/%s-%s/%s", pick(parts, nparts), pick(libs, nlibs), hex(16), hex(10) (ri(2) ? ".o" : ".rlib")), near(day + 150, 100))
}
