# Contributing

`./build.sh` builds the app and runs every check; it does not replace the app if one fails. Please add a check with each fix.

- **Never attach personal data.** The files in `~/Library/Application Support/Alfred` describe your face and hands. Describe a problem in words, or write a small made-up case.
- **Pages in `Checks/pages` are invented** by `Checks/make_pages.py`. Do not commit pages saved from a browser: they belong to others and may show who you are.
- To test on your own recordings and pages, keep them in `~/Library/Application Support/Alfred/Checks`; `alfred-checks` uses them if they are there.
- Say something is done only after checking that it is. Anything that sends, deletes or pays needs more care than anything else in this app.
- New voice lines: do not imitate a real person.
