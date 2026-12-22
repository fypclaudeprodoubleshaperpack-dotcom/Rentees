"""
Compare keyword search with smart (AI) search on labelled test queries
(success criterion 5: Precision@5 and Recall@5).

Run it from the server folder while the database has the sample data:
    .venv\\Scripts\\python evaluate_search.py

Precision@5 = how many of the first 5 results are correct / 5
Recall@5    = how many of the correct items are in the first 5 / number of correct items
"""
import ai
from database import SessionLocal
from models import Listing

# query -> titles that a person would call a correct answer
TEST_QUERIES = {
    "make holes in a concrete wall": ["Bosch hammer drill", "Cordless drill 18V with two batteries"],
    "cut wooden planks": ["DeWalt circular saw", "Bosch jigsaw"],
    "clean my car and driveway": ["Petrol pressure washer", "Wet and dry vacuum cleaner"],
    "electricity for a wedding": ["Petrol generator 7.5 kVA"],
    "smooth a table before painting": ["Makita orbital sander"],
    "reach the ceiling fan": ["Aluminium step ladder 8 ft"],
    "cut the grass in my garden": ["Petrol lawn mower"],
    "repair a motorbike": ["Socket wrench set 20 pieces", "Mechanic tool box"],
    "fix a broken metal gate": ["Arc welding machine", "Makita angle grinder"],
    "carry bricks and sand": ["Heavy duty wheelbarrow"],
    "remove old paint": ["Hot air heat gun", "Makita orbital sander"],
    "tighten screws on furniture": ["Cordless drill 18V with two batteries", "Screwdriver and tool rack set"],
}


def measure(smart: bool):
    precision, recall = [], []
    with SessionLocal() as db:
        listings = db.query(Listing).filter(Listing.status == "active").all()
        for query, correct in TEST_QUERIES.items():
            top5 = [l.title for l, _ in ai.rank(db, query, listings, smart)[:5]]
            hits = len([t for t in top5 if t in correct])
            precision.append(hits / 5)
            recall.append(hits / len(correct))
    return sum(precision) / len(precision), sum(recall) / len(recall)


if __name__ == "__main__":
    print(f"{'Method':<20}{'Precision@5':>12}{'Recall@5':>12}")
    p, r = measure(smart=False)
    print(f"{'Keyword search':<20}{p:>12.2f}{r:>12.2f}")
    if ai.get_model() is None:
        print("Smart search: the AI model is not installed (pip install -r requirements-ai.txt)")
    else:
        p, r = measure(smart=True)
        print(f"{'Smart (AI) search':<20}{p:>12.2f}{r:>12.2f}")
