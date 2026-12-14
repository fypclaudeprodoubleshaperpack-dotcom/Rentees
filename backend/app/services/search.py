"""Keyword search, AI search (FR-12) and recommendations (FR-13).

The AI part is kept simple and runs inside the API, with no extra library
and no outside service:

* Each listing gets a text vector (TF-IDF term weights) stored in
  ItemEmbedding. A query in plain words ("something to drill holes in a
  wall") becomes a vector too, widened with related words from a small
  concept list, and listings are ranked by cosine similarity combined
  with plain keyword matches.
* Hard filters (availability, budget, distance, category) are applied
  before ranking, so results always respect them.
* If anything in the AI ranking fails, search falls back to keyword
  search (NFR-09).

A sentence-embedding model (e.g. Sentence-BERT) could replace
`text_vector` later without changing the routes: bump MODEL_NAME and the
stored vectors are rebuilt.
"""
import logging
import math
import re
from collections import Counter, defaultdict

from sqlalchemy import func, or_, select

from ..models import (
    Address, Booking, BookingStatus, Category, Favourite, ItemEmbedding, Listing, RecentView,
)

log = logging.getLogger("rentease.search")

MODEL_NAME = "tfidf-concepts-v1"

STOPWORDS = set("""
a an and any are as at be but by can do for from get have i in is it its me my need
of on or our some something that the this to want we with you your looking rent renting
hire borrow item items thing things please good nice cheap near me who which where
""".split())

# Words that mean nearly the same thing for rentals. A query word pulls
# in the others of its group with a lower weight.
CONCEPTS = [
    "drill hammer screwdriver wall hole holes tool tools diy repair construction",
    "camera dslr lens photo photography video shoot vlog tripod",
    "tent camping camp hiking trip outdoor sleeping bag trek",
    "bike bicycle cycle cycling ride",
    "car vehicle drive driving travel",
    "party event wedding decoration lights sound speaker dj",
    "speaker sound audio music mic microphone",
    "projector screen presentation movie",
    "laptop computer notebook pc",
    "book books novel textbook study exam",
    "dress clothes clothing outfit suit wear wedding",
    "ladder height ceiling paint painting",
    "generator power electricity ups backup",
    "game gaming console playstation xbox controller",
    "kitchen cooking cook oven pot utensils",
    "garden gardening lawn mower grass",
    "baby stroller pram kid kids child",
    "gym fitness exercise workout weights",
    "clean cleaning vacuum washer pressure",
]

_concept_of = defaultdict(set)
for _group in CONCEPTS:
    _words = _group.split()
    for _w in _words:
        _concept_of[_w].update(w for w in _words if w != _w)


def stem(word):
    for suffix in ("ing", "es", "s"):
        if word.endswith(suffix) and len(word) - len(suffix) >= 3:
            if suffix == "es" and not word.endswith(("ches", "shes", "sses", "xes")):
                continue
            return word[: -len(suffix)]
    return word


def tokens(text):
    return [stem(w) for w in re.findall(r"[a-z0-9]+", (text or "").lower()) if w not in STOPWORDS and len(w) > 1]


def text_vector(text):
    """Term weights of a listing text: 1 + log(count)."""
    return {t: 1 + math.log(c) for t, c in Counter(tokens(text)).items()}


def query_vector(text):
    words = re.findall(r"[a-z0-9]+", (text or "").lower())
    vec = {}
    for w in words:
        if w in STOPWORDS:
            continue
        vec[stem(w)] = 1.0
        for related in _concept_of.get(w, ()):
            vec.setdefault(stem(related), 0.4)
    return vec


def vector_for(db, listing):
    """The stored vector of a listing, rebuilt if the text changed."""
    emb = listing.embedding
    if emb is None or emb.model_name != MODEL_NAME or emb.updated_at < listing.updated_at:
        vec = text_vector(listing.search_text)
        if emb is None:
            listing.embedding = ItemEmbedding(listing_id=listing.id, embedding=vec, model_name=MODEL_NAME)
        else:
            emb.embedding, emb.model_name = vec, MODEL_NAME
            emb.updated_at = max(listing.updated_at, emb.updated_at)
        db.flush()
        return vec
    return emb.embedding


def _idf(vectors):
    n = len(vectors)
    df = Counter()
    for v in vectors:
        df.update(v.keys())
    return {t: math.log((1 + n) / (1 + c)) + 1 for t, c in df.items()}


def _cosine(a, b, idf):
    dot = sum(w * b[t] * idf.get(t, 1) ** 2 for t, w in a.items() if t in b)
    if not dot:
        return 0.0
    na = math.sqrt(sum((w * idf.get(t, 1)) ** 2 for t, w in a.items()))
    nb = math.sqrt(sum((w * idf.get(t, 1)) ** 2 for t, w in b.items()))
    return dot / (na * nb)


def _like(text):
    return "%" + text.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_") + "%"


def keyword_filter(stmt, q):
    """Every word must appear in the title, description, category or area."""
    for word in (q or "").split():
        p = _like(word)
        stmt = stmt.where(or_(
            Listing.title.ilike(p, escape="\\"), Listing.description.ilike(p, escape="\\"),
            Listing.category.has(Category.name.ilike(p, escape="\\")), Listing.area_text.ilike(p, escape="\\"),
        ))
    return stmt


def semantic_rank(db, listings, q):
    """[(listing, score)] best first, only listings that match at all."""
    listings = list(listings)
    if not listings:
        return []
    vectors = [vector_for(db, item) for item in listings]
    idf = _idf(vectors)
    qvec = query_vector(q)
    raw = [w.lower() for w in re.findall(r"[a-zA-Z0-9]+", q) if w.lower() not in STOPWORDS]
    ranked = []
    for item, vec in zip(listings, vectors):
        sim = _cosine(qvec, vec, idf)
        text = item.search_text.lower()
        kw = sum(1 for w in raw if w in text) / len(raw) if raw else 0
        score = 0.7 * sim + 0.3 * kw
        if score > 0.05:
            ranked.append((item, round(score, 4)))
    ranked.sort(key=lambda p: -p[1])
    return ranked


def search(db, stmt, q, mode="keyword"):
    """Returns (statement or list of listings, mode used). `stmt` already has the hard filters."""
    if not q:
        return stmt, "none"
    if mode == "ai":
        try:
            with db.begin_nested():
                ranked = semantic_rank(db, db.scalars(stmt).unique(), q)
            for item, score in ranked:
                item.match_score = score
            return [item for item, _ in ranked], "ai"
        except Exception:  # the AI part must never break search
            log.exception("AI search failed, using keyword search")
    return keyword_filter(stmt, q), "keyword"


def distance_km(lat1, lng1, lat2, lng2):
    lat1, lng1, lat2, lng2 = map(math.radians, map(float, (lat1, lng1, lat2, lng2)))
    a = math.sin((lat2 - lat1) / 2) ** 2 + math.cos(lat1) * math.cos(lat2) * math.sin((lng2 - lng1) / 2) ** 2
    return 6371 * 2 * math.asin(math.sqrt(a))


def recommend(db, user, candidates, limit=10):
    """FR-13: listings for this user.

    `candidates` is a statement of active listings that are free today,
    without the user's own. Signals: past bookings, favourites and recently
    viewed items (their categories and text), the item's rating and, if the
    user saved an address with coordinates, the distance. Users without any
    history get popular listings.
    """
    if user is None:
        return popular(db, candidates, limit), "popular"

    booked = list(db.scalars(select(Listing).where(Listing.id.in_(
        select(Booking.listing_id).where(Booking.renter_id == user.id, Booking.status != BookingStatus.REJECTED)))))
    favs = list(db.scalars(select(Listing).join(Favourite, Favourite.listing_id == Listing.id)
                           .where(Favourite.user_id == user.id)))
    viewed = list(db.scalars(select(Listing).join(RecentView, RecentView.listing_id == Listing.id)
                             .where(RecentView.user_id == user.id).order_by(RecentView.viewed_at.desc()).limit(20)))
    signals = [(item, 3.0) for item in booked] + [(item, 2.0) for item in favs] + [(item, 1.0) for item in viewed]
    if not signals:
        return popular(db, candidates, limit), "popular"

    seen = {item.id for item in booked}
    cats = Counter()
    profile = Counter()
    budget = []
    for item, weight in signals:
        cats[item.category_id] += weight
        for t, w in vector_for(db, item).items():
            profile[t] += w * weight
        budget.append(float(item.daily_rate))
    top_cat = max(cats.values())
    avg_budget = sum(budget) / len(budget)

    home = db.scalar(select(Address).where(Address.user_id == user.id, Address.is_default.is_(True),
                                           Address.latitude.is_not(None)))
    pool = [c for c in db.scalars(candidates).unique() if c.id not in seen]
    vectors = [vector_for(db, c) for c in pool]
    idf = _idf(vectors + [dict(profile)])
    scored = []
    for item, vec in zip(pool, vectors):
        score = 0.45 * _cosine(profile, vec, idf)
        score += 0.25 * cats.get(item.category_id, 0) / top_cat
        score += 0.15 * (float(item.avg_rating or 3) / 5)
        # closer to what the user usually pays
        score += 0.10 * max(0.0, 1 - abs(float(item.daily_rate) - avg_budget) / max(avg_budget, 1))
        if home and item.latitude is not None:
            km = distance_km(home.latitude, home.longitude, item.latitude, item.longitude)
            score += 0.05 * max(0.0, 1 - km / 50)
        item.match_score = round(score, 4)
        scored.append(item)
    scored.sort(key=lambda i: -i.match_score)
    return scored[:limit], "personal"


def popular(db, candidates, limit=10):
    n_bookings = select(func.count(Booking.id)).where(Booking.listing_id == Listing.id).correlate(Listing).scalar_subquery()
    n_favs = select(func.count(Favourite.id)).where(Favourite.listing_id == Listing.id).correlate(Listing).scalar_subquery()
    stmt = candidates.order_by(None).order_by(n_bookings.desc(), n_favs.desc(), Listing.avg_rating.desc().nulls_last(),
                                              Listing.created_at.desc()).limit(limit)
    return list(db.scalars(stmt).unique())
