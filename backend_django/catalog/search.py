"""Keyword search, AI search (FR-12) and recommendations (FR-13).

The AI part is kept simple and runs inside Django, with no extra library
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
`text_vector` later without changing the views: bump MODEL_NAME and the
stored vectors are rebuilt.
"""
import logging
import math
import re
from collections import Counter, defaultdict

from django.db.models import Count, Q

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


def vector_for(listing):
    """The stored vector of a listing, rebuilt if the text changed."""
    from .models import ItemEmbedding

    try:
        emb = listing.embedding
    except ItemEmbedding.DoesNotExist:
        emb = None
    if emb is None or emb.model_name != MODEL_NAME or emb.updated_at < listing.updated_at:
        vec = text_vector(listing.search_text)
        ItemEmbedding.objects.update_or_create(listing=listing, defaults={"embedding": vec, "model_name": MODEL_NAME})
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


def keyword_filter(qs, q):
    """Every word must appear in the title, description, category or area."""
    for word in (q or "").split():
        qs = qs.filter(
            Q(title__icontains=word) | Q(description__icontains=word)
            | Q(category__name__icontains=word) | Q(area_text__icontains=word)
        )
    return qs


def semantic_rank(listings, q):
    """[(listing, score)] best first, only listings that match at all."""
    listings = list(listings)
    if not listings:
        return []
    vectors = [vector_for(item) for item in listings]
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


def search(qs, q, mode="keyword"):
    """Returns (listings, mode used). `qs` already has the hard filters."""
    if not q:
        return qs, "none"
    if mode == "ai":
        try:
            ranked = semantic_rank(qs.select_related("embedding"), q)
            for item, score in ranked:
                item.match_score = score
            return [item for item, _ in ranked], "ai"
        except Exception:  # the AI part must never break search
            log.exception("AI search failed, using keyword search")
    return keyword_filter(qs, q), "keyword"


def distance_km(lat1, lng1, lat2, lng2):
    lat1, lng1, lat2, lng2 = map(math.radians, map(float, (lat1, lng1, lat2, lng2)))
    a = math.sin((lat2 - lat1) / 2) ** 2 + math.cos(lat1) * math.cos(lat2) * math.sin((lng2 - lng1) / 2) ** 2
    return 6371 * 2 * math.asin(math.sqrt(a))


def recommend(user, candidates, limit=10):
    """FR-13: listings for this user.

    `candidates` are active listings that are free today, without the
    user's own. Signals: past bookings, favourites and recently viewed
    items (their categories and text), the item's rating and, if the
    user saved an address with coordinates, the distance. Users without
    any history get popular listings.
    """
    from rentals.models import Booking

    from .models import Listing

    if not user or not user.is_authenticated:
        return popular(candidates, limit), "popular"

    booked = list(Listing.objects.filter(bookings__renter=user).exclude(bookings__status__in=[
        Booking.Status.REJECTED]).distinct())
    favs = list(Listing.objects.filter(favourited_by__user=user))
    viewed = list(Listing.objects.filter(recent_views__user=user).order_by("-recent_views__viewed_at")[:20])
    signals = [(item, 3.0) for item in booked] + [(item, 2.0) for item in favs] + [(item, 1.0) for item in viewed]
    if not signals:
        return popular(candidates, limit), "popular"

    seen = {item.pk for item in booked}
    cats = Counter()
    profile = Counter()
    budget = []
    for item, weight in signals:
        cats[item.category_id] += weight
        for t, w in vector_for(item).items():
            profile[t] += w * weight
        budget.append(float(item.daily_rate))
    top_cat = max(cats.values())
    avg_budget = sum(budget) / len(budget)

    home = user.addresses.filter(is_default=True, latitude__isnull=False).first()
    pool = [c for c in candidates.select_related("embedding") if c.pk not in seen]
    vectors = [vector_for(c) for c in pool]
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


def popular(candidates, limit=10):
    return list(
        candidates.annotate(
            n_bookings=Count("bookings", distinct=True), n_favs=Count("favourited_by", distinct=True)
        ).order_by("-n_bookings", "-n_favs", "-avg_rating", "-created_at")[:limit]
    )
