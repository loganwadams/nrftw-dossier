#!/usr/bin/env python3
"""Deploy-time step (see .github/workflows/pages.yml): write a real HTML file for each clean
section URL so GitHub Pages answers /trove, /vendors, /cerim-builder and /media with HTTP 200.

Without these, those URLs had no file behind them: Pages served 404.html, whose script bounced
the visitor to /?p=... and the app restored the path. Fine for people, but search engines saw a
404 and refused to index anything but the homepage. GitHub Pages serves `trove.html` for a
request to `/trove` (no trailing slash, no directory), so the URL in the address bar is still the
clean one, the router's CLEAN_PATHS still match, and relative asset paths still resolve to the
site root. Each copy also gets its own <title>, description, canonical and og:url so the crawler
sees section-specific metadata before any script runs.

Run from the repo root. Outputs are build products, not source - they're .gitignored.
"""
import re, sys, html, os

SITE = 'https://wickeddossier.com'
PAGES = {
    'archive': ('Archive \u2014 No Rest for the Wicked Item Collections | Wicked Dossier',
                'Browse every collection in No Rest for the Wicked: the Trove of items, crafting recipes, infusions and enchantments.'),
    'trove': ('Trove — No Rest for the Wicked Item Database | Wicked Dossier',
              'Every No Rest for the Wicked item in one place: weapons, armor, shields, runes, gems, ingredients and crafting recipes, with stats, sources, crafting and upgrade materials.'),
    'vendors': ('Vendors — No Rest for the Wicked Merchants & Stock | Wicked Dossier',
                'Every vendor in No Rest for the Wicked, what they sell, their prices and where to find them in Sacrament and Marin Village.'),
    'building-projects': ('Building Projects \u2014 No Rest for the Wicked | Wicked Dossier',
                'Every Sacrament building project in No Rest for the Wicked and the materials each upgrade level needs.'),
    'building-projects/carolines-inn': ('Caroline\'s Tavern \u2014 Building Projects | Wicked Dossier',
                'Caroline\'s Tavern in No Rest for the Wicked: what each upgrade level adds and the materials it needs.'),
    'building-projects/danos-architecture-study': ('Danos\' Architecture Study \u2014 Building Projects | Wicked Dossier',
                'Danos\' Architecture Study in No Rest for the Wicked: what each upgrade level adds and the materials it needs.'),
    'building-projects/eleanors-enchantment-shop': ('Eleanor\'s Enchantment Shop \u2014 Building Projects | Wicked Dossier',
                'Eleanor\'s Enchantment Shop in No Rest for the Wicked: what each upgrade level adds and the materials it needs.'),
    'building-projects/fillmores-smithy': ('Fillmore\'s Smithy \u2014 Building Projects | Wicked Dossier',
                'Fillmore\'s Smithy in No Rest for the Wicked: what each upgrade level adds and the materials it needs.'),
    'building-projects/gordons-pantry': ('Gordon\'s Pantry \u2014 Building Projects | Wicked Dossier',
                'Gordon\'s Pantry in No Rest for the Wicked: what each upgrade level adds and the materials it needs.'),
    'building-projects/grinnichs-general-goods': ('Grinnich\'s General Goods \u2014 Building Projects | Wicked Dossier',
                'Grinnich\'s General Goods in No Rest for the Wicked: what each upgrade level adds and the materials it needs.'),
    'building-projects/markos-alchemy-stand': ('Markos\' Alchemy Stand \u2014 Building Projects | Wicked Dossier',
                'Markos\' Alchemy Stand in No Rest for the Wicked: what each upgrade level adds and the materials it needs.'),
    'building-projects/mira-and-meris-tailor-shop': ('Mira and Meri\'s Tailor Shop \u2014 Building Projects | Wicked Dossier',
                'Mira and Meri\'s Tailor Shop in No Rest for the Wicked: what each upgrade level adds and the materials it needs.'),
    'building-projects/whittackers-crafting-shack': ('Whittacker\'s Crafting Shack \u2014 Building Projects | Wicked Dossier',
                'Whittacker\'s Crafting Shack in No Rest for the Wicked: what each upgrade level adds and the materials it needs.'),
    'building-projects/gallows-scaffolding': ('Gallows Scaffolding \u2014 Building Projects | Wicked Dossier',
                'Gallows Scaffolding in No Rest for the Wicked: what each upgrade level adds and the materials it needs.'),
    'building-projects/lodgings-staircase': ('Lodgings Staircase \u2014 Building Projects | Wicked Dossier',
                'Lodgings Staircase in No Rest for the Wicked: what each upgrade level adds and the materials it needs.'),
    'building-projects/rookery-elevator': ('Rookery Elevator \u2014 Building Projects | Wicked Dossier',
                'Rookery Elevator in No Rest for the Wicked: what each upgrade level adds and the materials it needs.'),
    'bosses': ('Bosses \u2014 No Rest for the Wicked Boss Drops | Wicked Dossier',
               'Every boss in No Rest for the Wicked with its variants and the drops decoded from the game files.'),
    'map': ('Interactive Map \u2014 No Rest for the Wicked Isola Sacra & Black Trench | Wicked Dossier',
            'The in-game map of Isola Sacra and the Black Trench from No Rest for the Wicked, at full resolution, with vendor locations.'),
    'bounties-and-challenges': ('Bounties & Challenges \u2014 No Rest for the Wicked Captain Randolph | Wicked Dossier',
                 'Every bounty and challenge Captain Randolph offers in No Rest for the Wicked, by tier, with the game\'s own briefing for each.'),
    'bounties': ('Bounties & Challenges \u2014 No Rest for the Wicked Captain Randolph | Wicked Dossier',
                 'Every bounty and challenge Captain Randolph offers in No Rest for the Wicked, by tier, with the game\'s own briefing for each.'),
    'challenges': ('Challenges \u2014 No Rest for the Wicked Captain Randolph | Wicked Dossier',
                 'Captain Randolph\'s daily and weekly challenges in No Rest for the Wicked, with the briefing and objective for each.'),
    'cerim-builder': ('Cerim Builder — No Rest for the Wicked Build Planner | Wicked Dossier',
                      'Plan a No Rest for the Wicked build: pick weapons, armor, runes, gems and enchantments, see your stats and requirements, rate the build and share it with a link.'),
    'scribe-table': ('Scribe Table \u2014 No Rest for the Wicked | Wicked Dossier',
        'The Scribe Table screen from No Rest for the Wicked: every item with a recipe, by class, armor type and category.'),
    'research': ('Scribe Table \u2014 No Rest for the Wicked | Wicked Dossier',
        'The Scribe Table screen from No Rest for the Wicked: every item with a recipe, by class, armor type and category.'),
    'cerim-cores': ('Cerim Cores \u2014 No Rest for the Wicked | Wicked Dossier',
                    'Every Cerim Core in No Rest for the Wicked: effects, capacity cost, unlock level and how core slots and Core Capacity grow.'),
    'community-builds': ('Community Builds \u2014 No Rest for the Wicked Player Builds | Wicked Dossier',
               'Browse No Rest for the Wicked builds published by other players, open the full loadout and analysis, and copy any build into your own Cerim Builder.'),
    'cerim-builds': ('Cerim Builds \u2014 No Rest for the Wicked Build Planner & Community Builds | Wicked Dossier',
               'Plan your own No Rest for the Wicked build in the Cerim Builder, or browse and copy builds published by other players.'),
    'builds': ('Community Builds \u2014 No Rest for the Wicked Player Builds | Wicked Dossier',
               'Browse No Rest for the Wicked builds published by other players, open the full loadout and analysis, and copy any build into your own Cerim Builder.'),
    'crafting-recipes': ('Crafting Recipes \u2014 No Rest for the Wicked | Wicked Dossier',
                         'Every crafting and refinery recipe in No Rest for the Wicked: what each item takes to make, at which station, straight from the game files.'),
    'quests': ('Quests \u2014 No Rest for the Wicked Journal Entries | Wicked Dossier',
                'Every main and side quest in No Rest for the Wicked with the game\'s own journal entries, straight from the game files.'),
    'factions-and-classes': ('Factions & Classes \u2014 No Rest for the Wicked | Wicked Dossier',
                 'The factions of Isola Sacra and the classes of No Rest for the Wicked: who they are, how they fight and where they fit in the story of Sacrament.'),
    'items': ('Infusions & Enchantments \u2014 No Rest for the Wicked | Wicked Dossier',
              'How gear works in No Rest for the Wicked: infusions, enchantments, gems and the rules that decide what a weapon or armor piece can roll.'),
    'media': ('Media — No Rest for the Wicked Trailers & Videos | Wicked Dossier',
              'Official No Rest for the Wicked trailers, gameplay reveals and developer videos from Moon Studios.'),
}

src = open('index.html', encoding='utf-8').read()

def sub1(s, pattern, repl):
    s2, n = re.subn(pattern, repl, s, count=1)
    if n != 1:
        sys.exit('build-pages: pattern not found: ' + pattern)
    return s2

for slug, (title, desc) in PAGES.items():
    t, d = html.escape(title, quote=True), html.escape(desc, quote=True)
    url = f'{SITE}/{slug}'
    out = src
    out = sub1(out, r'<title>[^<]*</title>', f'<title>{t}</title>')
    out = sub1(out, r'<meta name="description" content="[^"]*">', f'<meta name="description" content="{d}">')
    out = sub1(out, r'<link rel="canonical" href="[^"]*">', f'<link rel="canonical" href="{url}">')
    out = sub1(out, r'<meta property="og:url" content="[^"]*">', f'<meta property="og:url" content="{url}">')
    out = sub1(out, r'<meta property="og:title" content="[^"]*">', f'<meta property="og:title" content="{t}">')
    out = sub1(out, r'<meta property="og:description" content="[^"]*">', f'<meta property="og:description" content="{d}">')
    out = sub1(out, r'<meta name="twitter:title" content="[^"]*">', f'<meta name="twitter:title" content="{t}">')
    out = sub1(out, r'<meta name="twitter:description" content="[^"]*">', f'<meta name="twitter:description" content="{d}">')
    if '/' in slug:
        # nested pages need the site root as their base before the browser starts fetching anything
        out = sub1(out, r'<meta charset="utf-8">', '<meta charset="utf-8"><base href="/">')
        os.makedirs(os.path.dirname(slug), exist_ok=True)
    open(f'{slug}.html', 'w', encoding='utf-8').write(out)
    print(f'wrote {slug}.html')
