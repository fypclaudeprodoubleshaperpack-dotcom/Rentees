from django.contrib import admin

from .models import Category, Favorite, Product, ProductImage


@admin.register(Category)
class CategoryAdmin(admin.ModelAdmin):
    list_display = ["name", "slug", "is_active", "sort_order"]
    prepopulated_fields = {"slug": ("name",)}


class ProductImageInline(admin.TabularInline):
    model = ProductImage
    extra = 0


@admin.register(Product)
class ProductAdmin(admin.ModelAdmin):
    list_display = ["title", "renter", "category", "status", "is_available",
                    "price_1_hour", "price_5_hours", "price_12_hours", "price_1_day"]
    list_filter = ["status", "is_available", "category"]
    search_fields = ["title", "renter__email"]
    inlines = [ProductImageInline]


admin.site.register(Favorite)
