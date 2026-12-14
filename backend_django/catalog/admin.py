from django.contrib import admin

from .models import AvailabilityBlock, Category, Favourite, Listing, ListingImage, ProhibitedItem, RecentView


@admin.register(Category)
class CategoryAdmin(admin.ModelAdmin):
    list_display = ["name", "is_prohibited", "is_active", "sort_order"]


@admin.register(ProhibitedItem)
class ProhibitedItemAdmin(admin.ModelAdmin):
    list_display = ["keyword", "rule_type", "note"]


class ImageInline(admin.TabularInline):
    model = ListingImage
    extra = 0


class BlockInline(admin.TabularInline):
    model = AvailabilityBlock
    extra = 0


@admin.register(Listing)
class ListingAdmin(admin.ModelAdmin):
    list_display = ["title", "owner", "category", "hourly_rate", "daily_rate", "deposit", "status", "avg_rating"]
    list_filter = ["status", "category", "condition"]
    search_fields = ["title", "owner__email"]
    inlines = [ImageInline, BlockInline]


admin.site.register(Favourite)
admin.site.register(RecentView)
