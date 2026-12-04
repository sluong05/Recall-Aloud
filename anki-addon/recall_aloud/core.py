"""Collection-side logic for Recall Aloud. Pure functions over an anki Collection,
so they can be tested without the Anki GUI. Always call these on Anki's main thread."""
from anki.utils import ids2str


def _clean_term(t):
    return "".join(ch for ch in t if ch not in '"()*\\:')


def build_query(deck="", tags=""):
    parts = []
    if deck:
        parts.append('"deck:%s"' % deck.replace("\\", "\\\\").replace('"', '\\"'))
    terms = [_clean_term(t) for t in tags.replace(",", " ").split()]
    terms = [t for t in terms if t]
    if terms:
        parts.append("(" + " OR ".join("tag:*%s*" % t for t in terms) + ")")
    parts.append("-is:suspended -is:buried")
    return " ".join(parts)


def deck_names(col):
    return sorted(d.name for d in col.decks.all_names_and_ids())


def due_cards(col, deck="", tags="", new_limit=20, limit=50):
    """Cards Anki considers due now (learning + review), then up to new_limit new cards."""
    limit = max(1, min(int(limit), 500))
    new_limit = max(0, min(int(new_limit), 500))
    base = build_query(deck, tags)
    due = col.find_cards(base + " is:due")
    due_ids = col.db.list(
        "select id from cards where id in %s order by type=2, due limit ?" % ids2str(due), limit
    ) if due else []
    room = min(new_limit, limit - len(due_ids))
    new = col.find_cards(base + " is:new") if room > 0 else []
    new_ids = col.db.list(
        "select id from cards where id in %s order by due, ord limit ?" % ids2str(new), room
    ) if new else []
    out = []
    for cid in due_ids + new_ids:
        card = col.get_card(cid)
        note = card.note()
        out.append({
            "id": cid,
            "q": card.question(),
            "a": card.answer(),
            "fields": "\x1f".join(note.fields),
            "tags": " ".join(note.tags),
            "deck": col.decks.name(card.did),
            "new": cid in new_ids,
        })
    return out


def answer_card(col, cid, ease):
    """Record a real review. ease: 1 = Again, 3 = Good."""
    ease = 1 if int(ease) <= 1 else 3
    card = col.get_card(int(cid))
    card.start_timer()
    col.sched.answerCard(card, ease)
    return {"cid": card.id, "ease": ease}


def add_basic_card(col, deck, front, back):
    front, back = str(front).strip(), str(back).strip()
    if not front or not back:
        raise ValueError("A card needs both a question and an answer")
    model = col.models.by_name("Basic") or col.models.current()
    did = col.decks.id(deck or "Recall Aloud", create=True)
    note = col.new_note(model)
    note.fields[0] = front
    if len(note.fields) > 1:
        note.fields[1] = back
    note.add_tag("recall_aloud")
    col.add_note(note, did)
    return {"nid": note.id}


def handle(col, action, p):
    if action == "ping":
        return {"ok": True}
    if action == "decks":
        return deck_names(col)
    if action == "cards":
        return due_cards(col, p.get("deck", ""), p.get("tags", ""), p.get("new_limit", 20), p.get("limit", 50))
    if action == "answer":
        return answer_card(col, p["cid"], p["ease"])
    if action == "add":
        return add_basic_card(col, p.get("deck", ""), p.get("front", ""), p.get("back", ""))
    raise ValueError("Unknown action: %s" % action)
