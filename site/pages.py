#!/usr/bin/env python3
"""Writes the overhear.zexa.se pages into site/public: the home page, the guide pages, sitemap.xml.

Run it after editing the text here: python3 site/pages.py. Every page gets a title, a meta
description, a canonical link, Open Graph tags and JSON-LD, so search engines can read it.
"""
import html
import json
from pathlib import Path

SITE = "https://overhear.zexa.se"
REPO = "https://github.com/aaronsuns/overhear"
DOWNLOAD = REPO + "/releases/latest"
VERSION = "0.1.4"
UPDATED = "2026-12-22"
OUT = Path(__file__).parent / "public"
REQS = "macOS 14.4 or later, Apple silicon (M1 or newer)."

HEAD = """<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{title}</title>
<meta name="description" content="{desc}">
<link rel="canonical" href="{url}">
<meta name="theme-color" content="#5b5bf0">
<meta name="color-scheme" content="light dark">
<link rel="icon" href="/favicon-32.png" type="image/png" sizes="32x32">
<link rel="apple-touch-icon" href="/apple-touch-icon.png">
<meta property="og:type" content="{ogtype}">
<meta property="og:site_name" content="overhear">
<meta property="og:title" content="{title}">
<meta property="og:description" content="{desc}">
<meta property="og:url" content="{url}">
<meta property="og:image" content="{SITE}/img/live-transcript.png">
<meta property="og:image:alt" content="overhear's live transcript window, each speaker's lines under their name">
<meta name="twitter:card" content="summary_large_image">
<link rel="stylesheet" href="/site.css">
{jsonld}
<script src="/r.js" defer></script>
</head>
<body>
<div class="bar"><div class="in">
  <a class="brand" href="/"><img src="/img/icon-64.png" alt="" width="28" height="28">overhear</a>
  <nav><a href="/#guides">Guides</a><a href="/#faq">FAQ</a><a href="{REPO}">GitHub</a></nav>
</div></div>
"""

FOOT = """<footer>
  <p><strong>overhear</strong> is free, with the source public (PolyForm Shield licence). <a href="{REPO}">Source code</a> ·
  <a href="{REPO}/issues">Questions and bug reports</a> · <a href="{REPO}/releases">All releases</a> ·
  <a href="https://zexa.se/support?ref=overhear">☕ Buy me a coffee</a> · <a href="https://ko-fi.com/aaronsuns">Ko-fi</a></p>
  <p>Guides: {guides}</p>
  <p>Made by <a href="https://zexa.se">Zexa</a>. Microsoft Teams is a trademark of Microsoft; overhear is not affiliated with Microsoft.</p>
</footer>
</body>
</html>
"""


def cta(label="Download overhear for Mac"):
    return (f'<div class="install"><a class="cta" href="{DOWNLOAD}">{label} <small>free · v{VERSION}</small></a>'
            f'<p>{REQS} Or <a href="/install-overhear-mac">build it from source</a>.</p></div>')


def ld(*objs):
    return "\n".join(f'<script type="application/ld+json">\n{json.dumps(o, ensure_ascii=False, indent=1)}\n</script>' for o in objs)


def faq_ld(faqs):
    return {"@context": "https://schema.org", "@type": "FAQPage",
            "mainEntity": [{"@type": "Question", "name": q, "acceptedAnswer": {"@type": "Answer", "text": a}} for q, a in faqs]}


def faq_html(faqs):
    return "\n".join(f"<h3>{html.escape(q)}</h3>\n<p>{html.escape(a)}</p>" for q, a in faqs)


GUIDES = []  # (slug, short name), filled by guide()


def page(slug, title, desc, body, jsonld, ogtype="article"):
    assert len(desc) <= 160, (slug, len(desc))
    url = SITE + ("/" + slug if slug else "/")
    guides = " · ".join(f'<a href="/{s}">{html.escape(n)}</a>' for s, n in GUIDES)
    text = (HEAD.format(title=html.escape(title), desc=html.escape(desc), url=url, ogtype=ogtype,
                        SITE=SITE, REPO=REPO, jsonld=jsonld)
            + body + FOOT.format(REPO=REPO, guides=guides))
    (OUT / ((slug or "index") + ".html")).write_text(text)


def guide(slug, short, title, desc, lead, sections, faqs):
    GUIDES.append((slug, short))
    def write():
        crumbs = {"@context": "https://schema.org", "@type": "BreadcrumbList", "itemListElement": [
            {"@type": "ListItem", "position": 1, "name": "overhear", "item": SITE + "/"},
            {"@type": "ListItem", "position": 2, "name": short, "item": f"{SITE}/{slug}"}]}
        article = {"@context": "https://schema.org", "@type": "Article", "headline": title, "description": desc,
                   "dateModified": UPDATED, "author": {"@type": "Person", "name": "Aaron Sun"},
                   "publisher": {"@type": "Organization", "name": "Zexa", "url": "https://zexa.se"},
                   "mainEntityOfPage": f"{SITE}/{slug}", "image": f"{SITE}/img/live-transcript.png"}
        body = (f'<main>\n<p class="crumbs"><a href="/">overhear</a> / {html.escape(short)}</p>\n'
                f"<h1>{html.escape(title)}</h1>\n<p class=\"lead\">{lead}</p>\n{cta()}\n"
                + "\n".join(f"<h2>{h}</h2>\n{b}" for h, b in sections)
                + f"\n<h2>Frequently asked questions</h2>\n{faq_html(faqs)}\n{cta()}\n</main>\n")
        page(slug, title, desc, body, ld(crumbs, article, faq_ld(faqs)))
    return write


def shot(name, alt, w, h):
    return f'<p><img class="shot" src="/img/{name}.png" alt="{html.escape(alt)}" width="{w}" height="{h}" loading="lazy"></p>'


# ---------------------------------------------------------------- guides

writers = [
guide("teams-meeting-transcription-mac", "Transcribe Teams meetings on Mac",
  "Transcribe Microsoft Teams meetings on your Mac, even when transcription is off",
  "Get a live transcript of any Teams meeting on a Mac, without the organizer turning on Teams transcription and without a bot joining the call.",
  "Teams only transcribes a meeting when the organizer allows it, and only some licences have it. overhear is a free Mac app that writes its own transcript from what you hear and say, for every meeting, on your Mac.",
  [("Why Teams transcription is often not there",
    "<p>Built-in transcription has to be switched on per meeting, is often turned off by policy, and isn't available in every licence or to guests. When you join someone else's meeting you usually can't change that. Meeting bots solve it by joining the call, which everyone sees and many companies block.</p>"),
   ("How overhear does it instead",
    "<ul><li>It listens to the Teams app's sound on your Mac (everyone else) and to your microphone (you), as two separate tracks.</li>"
    "<li>Both go through speech recognition models that run on the Mac. Lines appear in a live window within a couple of seconds.</li>"
    "<li>Nothing joins the meeting and nothing is uploaded. The others see no bot.</li>"
    "<li>When the meeting ends, the transcript is saved as a Markdown file, with each line marked with who spoke.</li></ul>"
    + shot("live-transcript", "The live transcript during a Teams meeting", 1520, 690)),
   ("Set it up once",
    "<ol><li>Download overhear, drag it into Applications and open it (<a href=\"/install-overhear-mac\">install guide</a>).</li>"
    "<li>Allow the microphone and system audio recording when it asks. It asks at launch, so no dialog interrupts a meeting.</li>"
    "<li>Join a Teams meeting. Recording starts by itself when Teams has had its microphone on for 3 seconds, and stops 20 seconds after the call ends.</li></ol>"
    "<p>A notification tells you when recording starts, with a <strong>Don't record this one</strong> button that deletes that meeting's transcript and audio.</p>"),
   ("Tell people you are transcribing",
    "<p>overhear doesn't announce itself in the meeting. Recording a conversation may need the others' consent where you live or work, so say so at the start.</p>")],
  [("Can I transcribe a Teams meeting if transcription is turned off?",
    "Yes. overhear transcribes what your Mac plays and records, so it works whatever the meeting's own transcription setting is. Tell the other people that you are transcribing."),
   ("Does a bot join the meeting?", "No. overhear runs only on your Mac and never joins the call."),
   ("Does it work with Zoom or Google Meet?",
    "Other apps can be added in Settings, but automatic start and stop has only been measured with Microsoft Teams so far."),
   ("Is my microphone recorded while I'm muted in Teams?",
    "Yes. overhear records your microphone even while you are muted in the meeting app, so what you say on mute ends up in the transcript.")]),

guide("offline-meeting-transcription-mac", "Offline transcription with local AI",
  "Private, offline meeting transcription on Mac with local AI models",
  "Meeting transcripts that never leave your Mac: on-device speech models on Apple silicon, no account, no cloud service, no API key.",
  "Most meeting transcription services upload your audio to a server. overhear does all of it on your Mac, with open speech models that run on the Apple Neural Engine.",
  [("What runs on your Mac",
    "<table><tr><th>Job</th><th>Model</th></tr>"
    "<tr><td>Live transcript during the meeting</td><td>NVIDIA Nemotron streaming ASR 0.6B</td></tr>"
    "<tr><td>More accurate transcript after the meeting</td><td>NVIDIA Parakeet TDT 0.6B v3</td></tr>"
    "<tr><td>Who is speaking, live</td><td>NVIDIA Streaming Sortformer</td></tr>"
    "<tr><td>Who is speaking, after the meeting</td><td>pyannote community-1 speaker diarization</td></tr></table>"
    "<p>They run through <a href=\"https://github.com/FluidInference/FluidAudio\">FluidAudio</a> as Core ML models. They are downloaded once, about 2.5 GB, the first time you record. After that overhear works without an internet connection.</p>"),
   ("What it doesn't do",
    "<ul><li>No account, no sign-in, no subscription.</li><li>No cloud speech service and no API key.</li>"
    "<li>No large language model: it transcribes, it doesn't summarise. The Markdown files are easy to hand to an AI of your choice later, local or not.</li></ul>"),
   ("Where your data goes",
    "<p>Transcripts go to a folder you choose, as one Markdown file per meeting. The audio is kept compressed for 30 days in a separate folder, so a meeting can be transcribed again with a better model, then deleted. Voices you name are stored as numbers that describe how a person sounds, not as audio, and only on your Mac.</p>"),
   ("Languages",
    "<p>English, Swedish and 23 other European languages, detected automatically.</p>"),
   ("How accurate is it?",
    "<p>Every change to the speech code is checked by an automated test: scripted meetings are spoken with the Mac's own voices and transcribed, and the result is compared word by word. On those meetings the after-meeting transcript gets about 98% of the words right. Real meetings with cross-talk, accents and bad microphones do worse; headphones help.</p>")],
  [("Does overhear work offline?",
    "Yes, after the speech models have been downloaded once (about 2.5 GB). Transcription itself never needs the internet."),
   ("Does overhear send my audio anywhere?", "No. Audio, transcripts and voices stay on your Mac. There is no server."),
   ("Which Macs can run it?", "Apple silicon Macs with macOS 14.4 or later. An M1 with 8 GB of memory is the minimum."),
   ("Does it use a local LLM?",
    "No. It uses speech recognition and speaker models, not a language model. The transcripts are plain Markdown, so you can summarise them with any local or cloud LLM yourself.")]),

guide("meeting-speaker-identification", "Who said what",
  "Who said what: speaker names in your meeting transcripts",
  "overhear tells the voices in a meeting apart and learns their names, so transcripts say who spoke, live and after the meeting.",
  "A transcript without names is hard to use. overhear separates the voices in each meeting and, once you have named a voice, recognises it in later meetings by itself.",
  [("Live, during the meeting",
    "<p>Your own lines come from your microphone and carry your name. The other side's lines are labelled Speaker 1, Speaker 2… as the meeting goes, up to four voices at a time, or with the name of a voice you have named before.</p>"),
   ("After the meeting",
    "<p>When the meeting ends overhear transcribes it again with a more accurate model, separates the voices again, and rewrites the file. This takes a minute or so in the background.</p>"),
   ("Name a voice once",
    "<p>Open <strong>Name speakers…</strong> from the menu, pick the meeting, and type the names of the voices you recognise. Each voice shows a few things it said and can be played back. The transcript is rewritten with the names, and the voices are remembered for next time.</p>"
    + shot("name-speakers", "The Name speakers window: one card per voice, with a quote and a name field", 1800, 1280)),
   ("Using your calendar",
    "<p>With <strong>Use the calendar event</strong> on, the file is named after the meeting in your calendar and the Name speakers window offers the invitees as names.</p>"),
   ("Limits",
    "<p>Similar voices can be merged into one, and one person can be split into two; give both the same name. Short replies such as \"good idea\" are the hardest to place.</p>")],
  [("How does overhear know who is speaking?",
    "It turns a few seconds of each voice into a voiceprint, 256 numbers that describe how the person sounds, and compares voices by those numbers."),
   ("Are voice recordings stored?",
    "Named voices are stored only as those numbers, on your Mac. Meeting audio is kept compressed for 30 days so you can listen while naming, then deleted."),
   ("How many speakers can it tell apart?",
    "Up to four at a time live; after the meeting there is no fixed limit, though more voices means more mistakes.")]),

guide("meetily-alternative", "overhear vs Meetily",
  "overhear vs Meetily: a free on-device meeting transcriber for Mac",
  "overhear vs Meetily: both transcribe meetings on your own computer. A fair comparison of platforms, summaries, speaker names and price.",
  "Meetily is a popular open-source meeting notetaker that also runs on your own computer. overhear does a narrower job on the Mac only, and gives away what Meetily sells in its Pro tier. Here is where each one is the better pick.",
  [("The short version",
    "<ul><li><strong>Pick Meetily</strong> if you use Windows or Linux, want AI summaries, or want one tool for any meeting app.</li>"
    "<li><strong>Pick overhear</strong> if you are on a Mac with Microsoft Teams and want a lightweight menu bar app that starts by itself, tells the voices apart, remembers their names and costs nothing, with no Pro tier.</li></ul>"),
   ("Side by side",
    "<table><tr><th></th><th>overhear</th><th>Meetily</th></tr>"
    "<tr><td>Price</td><td>Free, no paid tier</td><td>Community edition free; Pro $10 per user per month, billed yearly</td></tr>"
    "<tr><td>Licence</td><td>PolyForm Shield (source-available; free to use, not to resell)</td><td>MIT (community edition); a custom licence for the advanced version</td></tr>"
    "<tr><td>Platforms</td><td>macOS 14.4+, Apple silicon only</td><td>Windows, macOS (Apple silicon), Linux; Pro on Windows and macOS</td></tr>"
    "<tr><td>Starts by itself with a meeting</td><td>Yes, free (measured with Teams)</td><td>\"Auto-detect meetings\" is a Pro feature</td></tr>"
    "<tr><td>Speaker names</td><td>Free: voices are told apart, and a voice you name once is recognised in later meetings</td><td>Speaker identification is a Pro feature</td></tr>"
    "<tr><td>AI summaries</td><td>No: transcripts only</td><td>Yes, with templates (custom templates are Pro)</td></tr>"
    "<tr><td>Output</td><td>One Markdown file per meeting</td><td>Copy the summary as Markdown; Pro saves Markdown, PDF and DOCX</td></tr>"
    "<tr><td>Speech models</td><td>NVIDIA Nemotron (live) and Parakeet TDT v3 (after the meeting)</td><td>Whisper or Parakeet</td></tr>"
    "<tr><td>Where your audio goes</td><td>Nowhere: no cloud option exists</td><td>Local by default; cloud AI providers are optional with your own key</td></tr></table>"
    "<p class=\"small\">The Meetily column is taken from its <a href=\"https://meetily.ai/pricing\">pricing page</a>, website and <a href=\"https://github.com/Zackriya-Solutions/meetily\">README</a> as read on 22 December 2026. It may have changed; check theirs before deciding.</p>"),
   ("Why overhear exists",
    "<p>The popular tools I tried felt heavy for a simple need: a clean transcript of a meeting, on the Mac, without joining a bot to the call or paying monthly. overhear is that and nothing more: a menu bar app, two audio tracks (you and everyone else), local models, a Markdown file.</p>"
    + shot("live-transcript", "overhear's live transcript window, each speaker's lines under their name", 1520, 690)),
   ("What overhear does not do",
    "<ul><li>No Windows or Linux version, and no Intel Macs.</li><li>No AI summary or action items. The Markdown files are easy to hand to any AI later.</li>"
    "<li>Automatic start and stop has only been measured with Microsoft Teams; other meeting apps can be added in Settings.</li>"
    "<li>Not notarized by Apple, so macOS asks you to confirm it once. See the <a href=\"/install-overhear-mac\">install guide</a>.</li></ul>")],
  [("Is overhear really free?",
    "Yes. The source is public under the PolyForm Shield licence: free to use, including at work, but not to resell. There is no account, no trial and no paid tier. A coffee link in the footer is the only ask."),
   ("Does overhear have the Meetily Pro features?",
    "Two of them: starting by itself with your meeting and naming speakers, which Meetily lists as Pro. It does not have summaries, PDF or DOCX export, or Windows and Linux builds."),
   ("Can I use both?",
    "Yes. They don't conflict. Some people use overhear for the Teams transcript on a Mac and a summary tool on top of the Markdown file."),
   ("Is it legal to record my meetings?",
    "That depends on where you live and work. Tell the other people. overhear does not announce itself in the meeting.")]),

guide("install-overhear-mac", "Install overhear",
  "Install overhear on your Mac: download or build it yourself",
  "Install the free overhear app on macOS: the disk image, the one-time Open Anyway step for an app that isn't notarized, or build it from source.",
  "overhear is free, and its source is public. It isn't notarized by Apple, which needs a paid developer account, so macOS asks you to confirm it once.",
  [("Download it",
    "<ol><li>Download <code>overhear-" + VERSION + ".dmg</code> from the <a href=\"" + DOWNLOAD + "\">latest release</a>, open it and drag overhear into Applications.</li>"
    "<li>Double-click overhear in Applications. macOS says it could not verify the app; click <strong>Done</strong>.</li>"
    "<li>Open <strong>System Settings → Privacy &amp; Security</strong>, scroll to \"overhear was blocked\", click <strong>Open Anyway</strong> and confirm with your password. You do this once.</li></ol>"
    "<p>Or in Terminal: <code>xattr -dr com.apple.quarantine /Applications/overhear.app</code>, then open it normally. Do this only for a build you trust.</p>"),
   ("First launch",
    "<p>overhear appears in the menu bar and asks for the <strong>microphone</strong>, <strong>system audio recording</strong> and, optionally, <strong>notifications</strong> and <strong>calendars</strong>. The speech models download the first time it records.</p>"
    + shot("menu", "overhear's menu", 300, 337)),
   ("Build it yourself",
    "<p>Needs Swift 6.2 or later (Xcode 26, or its Command Line Tools). An app you build on your own Mac opens without the warning.</p>"
    "<pre><code>git clone " + REPO + ".git\ncd overhear\nscripts/make-signing-identity.sh   # optional, keeps permissions across rebuilds\nscripts/build-app.sh\nopen dist/overhear.app</code></pre>"),
   ("Uninstall",
    "<p>Quit overhear from its menu, move it to the Trash, and delete <code>~/Library/Application Support/overhear</code> (models, audio and voices). Your transcripts stay in the folder you chose.</p>")],
  [("Why does macOS say it can't verify overhear?",
    "The app is signed but not notarized by Apple, which needs a paid developer account. Use Open Anyway in Privacy & Security once, or build it yourself."),
   ("Why does it ask for permissions again after an update?",
    "Downloaded builds are signed ad hoc, so macOS treats each version as a new app. Allow them again; it asks at launch, not during a meeting."),
   ("Does it run on Intel Macs?", "No. The speech models need Apple silicon.")]),
]

# ---------------------------------------------------------------- home page

HOME_FAQ = [
  ("Is overhear free?", "Yes. It is free, with the source public under the PolyForm Shield licence (use it anywhere, including at work; just don't resell it), and there is no account and no subscription."),
  ("Can it transcribe a Teams meeting when transcription is turned off?",
   "Yes. It transcribes what your Mac plays and records, whatever the meeting's own setting is, and no bot joins the call. Tell the others that you are transcribing."),
  ("Does anything leave my Mac?", "No. Speech recognition runs on the Mac. Audio, transcripts and voices stay there."),
  ("Which languages does it understand?", "English, Swedish and 23 other European languages, detected automatically."),
  ("What do I get after a meeting?", "A Markdown file per meeting with a timestamp and a speaker on every line, ready to read, search or hand to an AI."),
  ("Which Macs does it run on?", "Apple silicon Macs with macOS 14.4 or later. An M1 with 8 GB of memory is the minimum."),
]

FEATURES = [
  ("Works when Teams transcription is off", "It listens on your Mac, so the meeting's own settings don't matter, and no bot joins the call."),
  ("Starts and stops by itself", "Recording begins when your Teams call does and ends when it ends. One click skips a meeting."),
  ("Live window", "Lines appear within a couple of seconds, grouped by speaker, while the meeting runs."),
  ("Knows who spoke", "Voices are told apart, and a voice you name once is recognised in later meetings."),
  ("Stays on your Mac", "On-device speech models. No account, no cloud, no API key, works offline."),
  ("Plain Markdown", "One file per meeting, with timestamps and speakers, ready to search or give to an AI."),
]


def home():
    app = {"@context": "https://schema.org", "@type": "SoftwareApplication", "name": "overhear",
           "description": "A free macOS menu bar app that transcribes Microsoft Teams meetings in real time on your Mac, even when meeting transcription is turned off. On-device speech models; nothing leaves the Mac.",
           "url": SITE + "/", "image": SITE + "/img/icon-512.png", "screenshot": SITE + "/img/live-transcript.png",
           "applicationCategory": "BusinessApplication", "operatingSystem": "macOS 14.4 or later",
           "downloadUrl": DOWNLOAD, "softwareVersion": VERSION, "license": "https://polyformproject.org/licenses/shield/1.0.0",
           "isAccessibleForFree": True, "offers": {"@type": "Offer", "price": "0", "priceCurrency": "USD"},
           "keywords": "Teams meeting transcription, meeting transcript Mac, offline transcription, local AI, speech to text, speaker diarization",
           "author": {"@type": "Person", "name": "Aaron Sun"},
           "publisher": {"@type": "Organization", "name": "Zexa", "url": "https://zexa.se"}}
    feats = "\n".join(f'<div class="f"><h3>{html.escape(t)}</h3><p>{html.escape(d)}</p></div>' for t, d in FEATURES)
    guides = "\n".join(f'<li><a href="/{s}">{html.escape(n)}</a></li>' for s, n in GUIDES)
    body = f"""<header class="hero">
  <img class="icon" src="/img/icon-128.png" alt="The overhear icon: a speech bubble with sound waves" width="96" height="96">
  <h1>Meeting transcripts on your Mac,<br>even when Teams transcription is off</h1>
  <p class="lead">overhear is a free menu bar app that writes a live transcript of your Microsoft Teams meetings, with who said what, using speech models that run on your Mac. No bot joins the call and nothing is uploaded.</p>
  <div class="ctas"><a class="cta" href="{DOWNLOAD}">Download for Mac <small>free · v{VERSION}</small></a>
  <a class="ghost" href="{REPO}">View on GitHub</a></div>
  <p class="small">{REQS} Source available, PolyForm Shield licence.</p>
</header>
<main>
{shot("live-transcript", "overhear's live transcript window during a meeting, each speaker's lines under their name", 1520, 690)}
<section class="grid">
{feats}
</section>

<h2>How it works</h2>
<ol class="steps">
<li><strong>Join your meeting as usual.</strong> overhear notices Teams using the microphone and starts recording two tracks: you, from your microphone, and everyone else, from Teams' sound.</li>
<li><strong>Read along live.</strong> On-device models turn speech into text within a couple of seconds and label each line with its speaker.</li>
<li><strong>Get the final transcript.</strong> After the call a more accurate model goes over the whole meeting and saves a Markdown file with names.</li>
</ol>

<div class="two">
{shot("name-speakers", "Name speakers: type a name once and overhear recognises that voice next time", 1800, 1280)}
{shot("settings", "Settings, with the voices overhear knows", 1800, 1120)}
</div>
<p class="caption">The names in these screenshots are made up; the voices are the Mac's own.</p>

<h2>Before you use it</h2>
<ul>
<li><strong>Tell people.</strong> Recording a conversation may need the others' consent where you live or work. overhear doesn't announce itself.</li>
<li><strong>Muting doesn't stop it.</strong> Your microphone is recorded even while you are muted in Teams.</li>
<li><strong>Use headphones</strong> for the cleanest transcript.</li>
</ul>

<h2 id="guides">Guides</h2>
<ul class="guides">
{guides}
</ul>

<h2 id="faq">Frequently asked questions</h2>
{faq_html(HOME_FAQ)}
{cta()}
</main>
"""
    page("", "overhear: free Teams meeting transcription on your Mac, offline",
         "Free Mac app that transcribes Microsoft Teams meetings live, even when transcription is off. On-device AI; nothing leaves your Mac.",
         body, ld(app, faq_ld(HOME_FAQ)), ogtype="website")


if __name__ == "__main__":
    for w in writers:
        w()
    home()
    urls = [""] + [s for s, _ in GUIDES]
    (OUT / "sitemap.xml").write_text('<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n'
        + "".join(f"  <url><loc>{SITE}/{u}</loc><lastmod>{UPDATED}</lastmod></url>\n" for u in urls) + "</urlset>\n")
    (OUT / "robots.txt").write_text(f"User-agent: *\nAllow: /\n\nSitemap: {SITE}/sitemap.xml\n")
    print("wrote", len(urls), "pages")
