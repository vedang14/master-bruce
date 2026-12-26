"""Writes Checks/pages/*.json: invented pages in the shape the app reads real ones (`--test page PID OUTPUT.json`).

Every company, person, place, price and score in them is made up. python3 Checks/make_pages.py
"""
import json
from pathlib import Path


class Page:
    def __init__(self, title):
        self.title, self.items = title, []

    def item(self, label, kind="link", url="", under="", opens=None):
        self.items.append(dict(label=label, kind=kind, url=url, under=under, group="", by="", value="", heading=False,
                               enabled=True, opens=kind == "button" if opens is None else opens))
        return len(self.items) - 1

    def press(self, label, kind="link", *children, url="", heading=False):
        i = self.item(label, kind, url)
        self.items[i]["heading"] = heading
        return dict(text=label, item=i, heading=heading, children=list(children))

    def save(self, *children):
        out = Path(__file__).parent / "pages"
        out.mkdir(exist_ok=True)
        page = dict(title=self.title, tree=t("", *children), items=self.items)
        (out / f"{self.name}.json").write_text(json.dumps(page, indent=1, ensure_ascii=False) + "\n")


def t(text, *children, heading=False):
    return dict(text=text, heading=heading, children=list(children))


def page(name, title):
    p = Page(title)
    p.name = name
    return p


# Flights, as one long label with its parts below it.
p = page("flights", "Port Elm to Lakeside | Example Flights")
rows = []
for price, stops, line, leaves, lands, day, hours in [
    (412, 1, "Air Juniper", "9:00 PM", "8:40 AM", 1, "11 hr 40 min"), (455, 0, "Northwind", "7:35 PM", "12:35 AM", 1, "3 hr 30 min"),
    (455, 0, "Northwind", "6:55 PM", "11:50 PM", 0, "3 hr 25 min"), (480, 0, "Paper Plane", "1:15 AM", "4:15 AM", 0, "2 hr 55 min"),
    (431, 1, "Kitefly", "7:30 PM", "9:45 AM", 1, "12 hr 45 min"), (990, 0, "Gold Heron", "8:10 AM", "11:20 AM", 0, "3 hr 10 min"),
    (1040, 0, "Gold Heron", "2:20 PM", "5:25 PM", 0, "3 hr 5 min")]:
    kind = "Nonstop flight" if stops == 0 else f"{stops} stop flight"
    label = (f"From {price} US dollars round trip total. {kind} with {line}. Leaves Port Elm Airport at {leaves} on Tuesday, January 5 and arrives at "
             f"Lakeside Airport at {lands} on {'Wednesday, January 6' if day else 'Tuesday, January 5'}. Total duration {hours}. Select flight")
    rows.append(t("", p.press(label), t(f"Departure time: {leaves}.", t(leaves)), t("–"), t(f"Arrival time: {lands}" + (" on Wednesday, January 6." if day else "."), t(lands), *([t("+"), t("1")] if day else [])),
                  t(line), t(f"Total duration {hours}.", t(hours)), t(kind + ".", t("Nonstop" if stops == 0 else f"{stops} stop")), t(f"{price} US dollars", t(f"${price:,}")), t("round trip"),
                  p.press(f"Flight details. Leaves Port Elm Airport at {leaves}", "button")))
p.save(t("Port Elm to Lakeside", heading=True), p.press("Sort by top flights", "button"), t("", *rows), t("Prices include taxes. Bag fees may apply."))

# Places to stay.
p = page("hotels", "Example Stays: search results: Lakeside")
rows = []
for name, price, score, reviews, km, extra in [("The Quiet Otter", 96, 8.1, 1204, 2.4, "Free cancellation"), ("Harbour Lantern Hotel", 141, 9.2, 877, 0.6, "Breakfast included"),
                                               ("Hotel Tamarind Court", 118, 8.8, 2310, 1.9, "Free cancellation"), ("Willow & Anchor", 210, 9.0, 412, 1.1, "Only 2 rooms left"), ("Station Rooms", 74, 6.9, 3055, 3.7, "No prepayment needed")]:
    rows.append(t("", p.press(name, heading=True), t("Lakeside"), t(f"{km} km from centre"), t(f"Scored {score}", t(str(score))), t(f"{reviews:,} reviews"), t(extra), t(f"Price ${price}", t(f"${price}")), p.press("See availability")))
p.save(t("Lakeside: 128 properties found", heading=True), t("", *rows))

# A shop, with a crossed-out price and one thing that shows no price.
p = page("shop", "Example Shop : desk lamp")
rows = []
for name, price, was, stars, reviews in [("Brightwell Clip Lamp, white", "14.90", None, 4.1, 812), ("Lumo Folding Desk Lamp with dimmer", "32.00", "45.00", 4.6, 5120), ("Orrery Brass Lamp", "89.00", None, 4.8, 64),
                                         ("Brightwell Tall Desk Lamp", "27.50", None, 4.3, 1930), ("Pinecone Night Lamp", None, None, 4.0, 11)]:
    rows.append(t("", p.press(name, heading=True), t(f"{stars} out of 5 stars"), t(f"{reviews:,} ratings"), *([t(f"${price}")] if price else [t("Currently unavailable")]), *([t(f"List Price: ${was}")] if was else []), p.press("Add to cart", "button")))
p.save(t("1-5 of 240 results for desk lamp", heading=True), t("", *rows))

# A table with a head.
p = page("league", "Hill League table - Example Sport")
head = ["Team", "Played", "Won", "Drawn", "Lost", "Goals For", "Goals Against", "Goal Difference", "Points"]
teams = [("Ashford Owls", 17, 11, 4, 2, 33, 12), ("Brook Rovers", 17, 11, 2, 4, 36, 18), ("Cinder Hill", 17, 8, 5, 4, 27, 20), ("Dunmere Town", 17, 5, 3, 9, 19, 29), ("Eastgate Athletic", 17, 2, 4, 11, 11, 38)]
p.save(t("Hill League", heading=True), t("", t("", *[t(h) for h in head]), *[t("", *[t(str(x)) for x in (n, pl, w, d, l, f, a, f - a, 3 * w + d)]) for n, pl, w, d, l, f, a in teams]))

# Videos.
p = page("videos", "slow piano - Example Tube")
p.save(t("", *[t("", p.press(name, heading=True, url=f"https://video.example/watch?v={i}"), t(long), t(who), t(f"{views} views"), t(old)) for i, (name, long, who, views, old) in enumerate(
    [("Slow Piano for Rainy Evenings", "3:02:11", "Marrow Keys", "1.2M", "2 years ago"), ("One Hour of Quiet Piano", "1:00:40", "Fern Studio", "310K", "3 weeks ago"),
     ("Piano by the Lake (live)", "12:09", "Lakeside Hall", "48K", "1 day ago"), ("Learn a Slow Waltz", "8:55", "Marrow Keys", "7.3M", "5 years ago")])]))

# One product in two sizes.
p = page("product", "Buy the Foldaway Bicycle - Example Cycles")
p.save(t("Foldaway Bicycle", heading=True), t("Choose your size"), t("", t("16-inch", heading=True), t("From $620"), p.press("Select 16-inch", "button")), t("", t("20-inch", heading=True), t("From $740"), p.press("Select 20-inch", "button")), t("Free delivery in 5 days."))

# An article.
p = page("article", "Saltmarsh Lighthouse - Example Encyclopedia")
p.save(t("Saltmarsh Lighthouse", heading=True), t("Saltmarsh Lighthouse is a stone lighthouse on the invented coast of Merrow. It is 41 metres (135 ft) tall and was first lit on 3 May 1868."),
       t("History", heading=True), t("It was designed by the engineer Odile Farrant, who also designed the harbour wall. Building took six years because the sea carried away the first foundations in the winter of 1863."),
       t("Odile Farrant died in 1901. Her drawings are kept in the town library."), t("Today", heading=True), t("The light has worked without a keeper since 1984. Visitors may climb the 196 steps on summer weekends."), p.press("Edit this page"))

# A notice, to be answered by the language model.
p = page("notice", "Visiting the Lakeside Museum")
p.save(t("Plan your visit", heading=True), t("Tickets", heading=True), t("Adults pay $18, seniors $12 and students $9. Children under 12 enter free."), t("Tickets can be bought at the door. Booking ahead is not required."),
       t("Opening hours", heading=True), t("The museum is open from 10 am to 5 pm and closed on Mondays."), t("The entrance is at 4 Mill Street."), p.press("Buy tickets"))
