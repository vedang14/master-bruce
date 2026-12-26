"""Everything Alfred can say, by the reply it belongs to.

python3 Voice/lines.py CLIPS writes CLIPS/clips.json. Then the tools build (`./build.sh tools`): `Alfred --voice CLIPS 41` records it, and check.py picks the good takes."""

# Several ways to say the same, so it never sounds like a machine repeating itself.
REPLIES = {
    # Prompt and short when it is done; he takes a breath ("Ah", "Hmm") only to think or to break bad news.
    # "Master Bruce" in about one line of four.
    "minimised": ["Out of your way, Master Bruce.", "Minimised.", "Done, it's put away."],
    "back": ["Here it is.", "Back again, Master Bruce.", "Restored."],
    "full": ["Full screen.", "Full screen, Master Bruce.", "Done, the whole screen is yours."],
    "already full": ["It's already full screen."],
    "left full": ["Back to a normal window.", "Done, out of full screen."],
    "larger": ["That's as large as it goes."],
    "closed": ["Closed.", "Closed, Master Bruce.", "Done, that's closed."],
    "new tab": ["New tab ready.", "A new tab for you."],
    "tab closed": ["Tab closed.", "Done, that tab is closed."],
    "search": ["Searching now.", "Right away, Master Bruce.", "Let's see what we can find."],
    "laptop": ["You're on the laptop.", "Over to the laptop."],
    "screen": ["Screen switched.", "Done, you're on that screen."],
    "opened": ["Right away.", "It's open.", "Certainly, Master Bruce."],
    "all": ["All done, Master Bruce.", "All done.", "Done, every step."],
    "videos": ["Here are the videos.", "Your videos, Master Bruce."],
    "noted": ["Noted.", "It's in your notes.", "Noted, Master Bruce."],
    "looking": ["Hmm. Let me see.", "Ah, one moment, Master Bruce.", "Um, let me look into that.", "Let me find out for you."],
    # not done
    "no answer": ["Hmm. I couldn't get an answer just now.", "Ah. No answer on that one, I'm sorry."],
    "answers off": ["Answers are switched off."],
    "unknown": ["Ah. I can't do that one yet, I'm afraid.", "I'm sorry, could you say that again?", "Hmm, once more, please, Master Bruce."],
    "no window": ["There's no window on this screen.", "Nothing is open here."],
    "won't minimise": ["This one won't minimise."],
    "won't grow": ["This one won't get any larger."],
    "not full": ["It isn't in full screen."],
    "won't leave": ["It won't leave full screen."],
    "nothing to close": ["There's nothing to close here."],
    "won't close": ["Hmm. It won't close, I'm sorry."],
    "nothing back": ["There's nothing to bring back.", "Nothing is minimised here."],
    "no screen": ["I can't find that screen."],
    "no scroll": ["There's nothing to scroll here."],
    "last": ["That's the last desktop.", "Nothing further that way."],
    "first": ["That's the first desktop.", "You're already at the first one."],
    "only": ["There's only one desktop here."],
    "didn't move": ["The desktop didn't move."],
    "not found": ["Hmm. I can't find that one.", "Ah, I couldn't find that, Master Bruce."],
    "search what": ["What shall I search for?"],
    "busy": ["One moment, still on the last one."],
    "permission": ["I need your permission first. It's in the settings."],
    "failed": ["Ah. That didn't work, I'm sorry.", "Hmm. I'm afraid that didn't work."],
}

# Said as "Safari's open" and "Here's Safari". Others get "Right away". Key: the name Alfred uses; value: how to say it.
NAMES = {n.lower(): n for n in """Safari|Google Chrome|Firefox|Comet|Cursor|Claude|Obsidian|Granola|Keynote|Numbers|Pages|GarageBand
App Store|Books|Calculator|Calendar|Clock|Contacts|FaceTime|Finder|Freeform|Journal|Mail|Maps|Messages|Music|News|Notes|Passwords|Photos
Podcasts|Preview|Reminders|Shortcuts|Stocks|System Settings|Terminal|Weather|Spotify|Slack|Notion|Figma|Linear|Discord|WhatsApp|Telegram
Arc|Microsoft Word|Microsoft Excel|Microsoft PowerPoint|Microsoft Teams|Microsoft Outlook|Visual Studio Code""".replace("\n", "|").split("|")}
NAMES |= {
    "facetime": "Face Time",
    "imovie": "Eye Movie", "xcode": "Ex Code", "tv": "Apple TV", "zoom.us": "Zoom", "home": "Home", "findmy": "Find My", "voicememos": "Voice Memos",
    "quicktime player": "QuickTime", "wispr flow": "Whisper Flow", "textedit": "Text Edit", "chatgpt": "Chat G P T", "1password": "One Password",
    "app store": "the App Store",
    # folders
    "downloads": "your Downloads", "documents": "your Documents", "desktop": "your Desktop", "pictures": "your Pictures", "movies": "your Movies", "applications": "your Applications",
    # websites
    "youtube.com": "YouTube", "mail.google.com": "Gmail", "google.com": "Google", "github.com": "Git Hub", "linkedin.com": "Linked In", "x.com": "Ex",
    "instagram.com": "Instagram", "facebook.com": "Facebook", "reddit.com": "Reddit", "netflix.com": "Netflix", "amazon.com": "Amazon",
    "wikipedia.org": "Wikipedia", "docs.google.com": "Google Docs", "sheets.google.com": "Google Sheets", "drive.google.com": "Google Drive",
    "calendar.google.com": "Google Calendar", "maps.google.com": "Google Maps",
}
# The same thing under another name.
SAME = {"web.whatsapp.com": "whatsapp", "chatgpt.com": "chatgpt", "claude.ai": "claude", "app.slack.com": "slack", "open.spotify.com": "spotify", "notion.so": "notion",
        "figma.com": "figma", "linear.app": "linear", "outlook.office.com": "microsoft outlook", "zoom.us/": "zoom.us", "discord.com/app": "discord"}


# At the end, so the numbers of the older recordings stay the same.
LATER = {
    "which video": ["Which video, Master Bruce?", "Which one would you like?"],
    "not here": ["Hmm. I can't see that on this page.", "I'm afraid that isn't on this page."],
    "no video": ["Hmm. I couldn't find that video.", "Ah, no video like that, I'm sorry."],
    "by hand": ["That one is safer to press yourself."],
    "to what": ["What should I change it to?", "Change it to what, Master Bruce?"],
    "not that day": ["That day isn't available.", "I can't pick that day."],
    "number": ["Which one?", "Which number?"],
    "sure": ["Shall I go ahead, Master Bruce?", "Are you sure? Just say yes."],
    "asks": ["Ah, it's asking you something first.", "It needs an answer from you first."],
}


def everything():
    """(reply, words) for every clip."""
    for key, ways in REPLIES.items():
        for words in ways:
            yield key, words
    for key, name in NAMES.items():
        if name == "your Desktop":
            pair = "Your Desktop's open.", "Here's your Desktop."
        elif name.startswith("your "):
            pair = f"Done, {name} folder is open.", f"Here's {name} folder."
        elif name.endswith("s"):  # "Numbers's" cannot be said
            pair = f"Done, {name} is open.", f"Here's {name}."
        else:
            pair = f"{name[0].upper() + name[1:]}'s open.", f"Here's {name}."
        for words in pair:
            yield "open " + key, words
    for key, ways in LATER.items():
        for words in ways:
            yield key, words


if __name__ == "__main__":
    import json, sys
    from pathlib import Path
    out = Path(sys.argv[1])
    out.mkdir(parents=True, exist_ok=True)
    old = out / "clips.json"
    was = {c["id"]: c["words"] for c in json.loads(old.read_text())} if old.exists() else {}
    clips = [{"id": i, "key": k, "words": w} for i, (k, w) in enumerate(everything())]
    for c in clips:  # reworded: its takes no longer fit
        if was.get(c["id"]) != c["words"]:
            for f in out.glob(f"{c['id']:03d}-*.wav"):
                f.unlink()
    old.write_text(json.dumps(clips))
    print(len(clips), "lines")
