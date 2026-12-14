from django.urls import path
from rest_framework.routers import DefaultRouter

from . import views

router = DefaultRouter()
router.register("categories", views.CategoryViewSet, basename="category")
router.register("listings", views.ListingViewSet, basename="listing")
router.register("my/listings", views.MyListingViewSet, basename="my-listing")
router.register("favourites", views.FavouriteViewSet, basename="favourite")

urlpatterns = [
    path("prohibited-items/", views.ProhibitedItemListView.as_view(), name="prohibited-items"),
    path("recent-views/", views.RecentViewList.as_view(), name="recent-views"),
] + router.urls
