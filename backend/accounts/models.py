from django.contrib.auth.models import AbstractUser, BaseUserManager
from django.db import models
from django.db.models.signals import post_delete
from django.dispatch import receiver

from .storage import id_card_path, private_storage


class UserManager(BaseUserManager):
    use_in_migrations = True

    def _create_user(self, email, password, **extra):
        if not email:
            raise ValueError("Email is required")
        email = self.normalize_email(email).lower()
        user = self.model(email=email, **extra)
        user.set_password(password)
        user.save(using=self._db)
        return user

    def create_user(self, email, password=None, **extra):
        extra.setdefault("is_staff", False)
        extra.setdefault("is_superuser", False)
        return self._create_user(email, password, **extra)

    def create_superuser(self, email, password=None, **extra):
        extra.setdefault("is_staff", True)
        extra.setdefault("is_superuser", True)
        extra.setdefault("role", User.Role.ADMIN)
        extra.setdefault("is_approved", True)
        return self._create_user(email, password, **extra)


class User(AbstractUser):
    class Role(models.TextChoices):
        ADMIN = "admin", "Admin"
        RENTER = "renter", "Renter"
        CUSTOMER = "customer", "Customer"

    username = None
    email = models.EmailField(unique=True)
    full_name = models.CharField(max_length=150)
    phone = models.CharField(max_length=30, blank=True)
    role = models.CharField(max_length=10, choices=Role.choices, default=Role.CUSTOMER, db_index=True)
    avatar = models.ImageField(upload_to="avatars/", blank=True, null=True)
    address = models.CharField(max_length=255, blank=True)
    city = models.CharField(max_length=100, blank=True)
    # Renters may need admin approval before they can list products
    is_approved = models.BooleanField(default=True)
    # Government-issued ID card photos, required at sign-up for renters and
    # customers. Stored privately (see storage.py); only admins can view them.
    id_card_front = models.ImageField(upload_to=id_card_path, storage=private_storage, blank=True)
    id_card_back = models.ImageField(upload_to=id_card_path, storage=private_storage, blank=True)
    # Firebase Cloud Messaging token from the Flutter app (for push notifications)
    fcm_token = models.CharField(max_length=255, blank=True)

    USERNAME_FIELD = "email"
    REQUIRED_FIELDS = ["full_name"]

    objects = UserManager()

    class Meta:
        ordering = ["-date_joined"]

    def __str__(self):
        return f"{self.full_name} <{self.email}> ({self.role})"

    @property
    def is_admin_role(self):
        return self.role == self.Role.ADMIN or self.is_superuser

    @property
    def has_id_card(self):
        return bool(self.id_card_front and self.id_card_back)

    def save(self, *args, **kwargs):
        if self.role == self.Role.ADMIN:
            self.is_staff = True
        super().save(*args, **kwargs)


@receiver(post_delete, sender=User)
def _delete_id_cards(sender, instance, **kwargs):
    """Don't leave identity documents behind when an account is deleted."""
    for f in (instance.id_card_front, instance.id_card_back):
        if f:
            f.delete(save=False)
