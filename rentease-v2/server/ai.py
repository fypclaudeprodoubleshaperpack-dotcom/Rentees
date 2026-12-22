"""
AI module (AIService and SearchService in Chapter 3, FR-12 and FR-13).

Semantic search: every listing gets a list of numbers (an "embedding") made by a
pre-trained text model (sentence-transformers, all-MiniLM-L6-v2). Texts with a
similar meaning get similar numbers, so "something to make holes in a wall"
finds "Bosch hammer drill" even with no shared words.

If the model is not installed, everything falls back to keyword search (FR-12.5).
Install it with:  pip install -r requirements-ai.txt
"""
import math
from collections import Counter
from datetime import datetime

from sqlalchemy.orm import Session

from models import Booking, Favourite, ItemEmbedding, Listing, RecentView

MODEL_NAME = "all-MiniLM-L6-v2"
_model = None
_model_failed = False


def get_model():
    """Load the model once. Returns None if it is not available."""
    global _model, _model_failed
    if _model is None and not _model_failed:
        try:
            from sentence_transformers import SentenceTransformer
            _model = SentenceTransformer(MODEL_NAME)
        except Exception as error:
            print("AI model not available, using keyword search only:", error)
            _model_failed = True
    return _model


def embed(text: str) -> list[float] | None:
    model = get_model()
    if model is None:
        return None
    return model.encode(text, normalize_embeddings=True).tolist()


def listing_text(listing: Listing) -> str:
    return f"{listing.title}. {listing.category.name}. {listing.description}"


def save_listing_embedding(db: Session, listing: Listing):
    """Make (or remake) the embedding of one listing (FR-12.1)."""
    vector = embed(listing_text(listing))
    if vector is None:
        return
    row = db.get(ItemEmbedding, listing.listing_id)
    if row is None:
        row = ItemEmbedding(listing_id=listing.listing_id, embedding=vector, model_name=MODEL_NAME)
        db.add(row)
    row.embedding, row.updated_at = vector, datetime.now()


def fill_missing_embeddings(db: Session):
    """At start: make embeddings for listings that don't have one yet."""
    if get_model() is None:
        return
    for listing in db.query(Listing).filter(Listing.status != "deleted"):
        row = db.get(ItemEmbedding, listing.listing_id)
        if row is None or row.model_name != MODEL_NAME:
            save_listing_embedding(db, listing)
    db.commit()


def cosine(a: list[float], b: list[float]) -> float:
    dot = sum(x * y for x, y in zip(a, b))
    size = math.sqrt(sum(x * x for x in a)) * math.sqrt(sum(y * y for y in b))
    return dot / size if size else 0.0


COMMON_WORDS = {"a", "an", "the", "for", "to", "of", "in", "on", "and", "or", "with", "i", "my",
                "need", "want", "something", "some", "rent", "is", "it", "at", "from", "can"}


def keyword_score(query: str, listing: Listing) -> float:
    """Share of the query words that appear in the listing (0 to 1)."""
    words = [w for w in query.lower().split() if len(w) > 1 and w not in COMMON_WORDS]
    if not words:
        return 0.0
    text = listing_text(listing).lower()
    return sum(1 for w in words if w in text) / len(words)


def rank(db: Session, query: str, listings: list[Listing], smart: bool) -> list[tuple[Listing, float]]:
    """Order listings for a search text.

    Keyword mode: only listings that contain a query word.
    Smart (hybrid) mode: 0.7 x meaning similarity + 0.3 x keyword match (FR-12.3).
    The hard filters (dates, price, distance) were already applied before this.
    """
    query_vector = embed(query) if smart else None
    results = []
    for listing in listings:
        kw = keyword_score(query, listing)
        if query_vector is None:
            if kw > 0:
                results.append((listing, kw))
            continue
        row = db.get(ItemEmbedding, listing.listing_id)
        meaning = cosine(query_vector, row.embedding) if row else 0.0
        score = 0.7 * meaning + 0.3 * kw
        if score > 0.25 or kw > 0:
            results.append((listing, score))
    results.sort(key=lambda pair: pair[1], reverse=True)
    return results


def recommend(db: Session, user, listings: list[Listing], distance_of) -> list[Listing]:
    """Personal recommendations (FR-13).

    Score = liked categories + rating + closeness + meaning similarity to the
    items this user already viewed or saved. A new user with no history gets
    popular nearby items (FR-13.3).
    """
    seen_ids = []
    if user:
        seen_ids = [v.listing_id for v in db.query(RecentView).filter_by(user_id=user.user_id)
                    .order_by(RecentView.viewed_at.desc()).limit(20)]
        seen_ids += [f.listing_id for f in db.query(Favourite).filter_by(user_id=user.user_id)]
        seen_ids += [b.listing_id for b in db.query(Booking).filter_by(renter_id=user.user_id)]

    seen = [db.get(Listing, i) for i in seen_ids]
    liked_categories = Counter(l.category_id for l in seen if l)
    vectors = [r.embedding for r in (db.get(ItemEmbedding, i) for i in seen_ids) if r]
    profile = [sum(col) / len(vectors) for col in zip(*vectors)] if vectors else None
    popular = Counter(b.listing_id for b in db.query(Booking.listing_id).all())

    def score(listing: Listing) -> float:
        rating = float(listing.avg_rating or 3) / 5
        km = distance_of(listing)
        closeness = 1 / (1 + km / 10) if km is not None else 0.5
        if not seen:          # new user: popular items near them
            return popular[listing.listing_id] * 0.5 + rating + closeness
        total = liked_categories[listing.category_id] * 0.5 + rating + closeness
        if profile:
            row = db.get(ItemEmbedding, listing.listing_id)
            if row:
                total += 2 * cosine(profile, row.embedding)
        return total

    return sorted(listings, key=score, reverse=True)
