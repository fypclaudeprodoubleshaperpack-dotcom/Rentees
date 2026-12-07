import django_filters

from .models import PLAN_PRICE_FIELD, Product, RentalPlan


class ProductFilter(django_filters.FilterSet):
    """
    ?category=3&city=dubai&renter=7&plan=day_1&min_price=10&max_price=100
    min_price/max_price apply to the price of `plan` (default: 1 day).
    `plan` alone keeps only products that offer that plan.
    """

    city = django_filters.CharFilter(field_name="city", lookup_expr="iexact")
    plan = django_filters.ChoiceFilter(choices=RentalPlan.choices, method="filter_plan")
    min_price = django_filters.NumberFilter(method="filter_min")
    max_price = django_filters.NumberFilter(method="filter_max")

    class Meta:
        model = Product
        fields = ["category", "city", "renter", "status", "is_available"]

    def _field(self):
        return PLAN_PRICE_FIELD.get(self.data.get("plan") or RentalPlan.DAY_1, "price_1_day")

    def filter_plan(self, qs, name, value):
        return qs.filter(**{f"{PLAN_PRICE_FIELD[value]}__isnull": False})

    def filter_min(self, qs, name, value):
        return qs.filter(**{f"{self._field()}__gte": value})

    def filter_max(self, qs, name, value):
        return qs.filter(**{f"{self._field()}__lte": value})
