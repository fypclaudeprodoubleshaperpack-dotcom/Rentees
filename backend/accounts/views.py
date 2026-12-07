import mimetypes

from django.contrib.auth import update_session_auth_hash
from django.contrib.auth.models import update_last_login
from django.db.models import Count, ProtectedError
from django.http import FileResponse
from drf_spectacular.utils import extend_schema
from rest_framework import generics, status, viewsets
from rest_framework.decorators import action
from rest_framework.permissions import AllowAny, IsAuthenticated
from rest_framework.response import Response
from rest_framework.views import APIView
from rest_framework_simplejwt.exceptions import TokenError
from rest_framework_simplejwt.tokens import RefreshToken

from config.permissions import IsAdminRole

from .models import User
from .serializers import (
    AdminUserSerializer, ChangePasswordSerializer, IdCardUploadSerializer, LoginSerializer,
    LogoutSerializer, ProfileUpdateSerializer, RegisterSerializer, UserSerializer,
    needs_approval, tokens_for,
)


class RegisterView(generics.GenericAPIView):
    """Register as a renter or a customer. Returns JWT tokens + the user."""

    permission_classes = [AllowAny]
    serializer_class = RegisterSerializer

    def post(self, request):
        s = self.get_serializer(data=request.data)
        s.is_valid(raise_exception=True)
        user = s.save()
        return Response(
            {"user": UserSerializer(user, context={"request": request}).data, **tokens_for(user)},
            status=status.HTTP_201_CREATED,
        )


class LoginView(generics.GenericAPIView):
    """Log in with email + password. Returns JWT tokens + the user (with role)."""

    permission_classes = [AllowAny]
    serializer_class = LoginSerializer

    def post(self, request):
        s = self.get_serializer(data=request.data)
        s.is_valid(raise_exception=True)
        user = s.validated_data["user"]
        update_last_login(None, user)
        return Response({"user": UserSerializer(user, context={"request": request}).data, **tokens_for(user)})


class LogoutView(generics.GenericAPIView):
    """Blacklist the refresh token so it cannot be used again."""

    serializer_class = LogoutSerializer

    def post(self, request):
        s = self.get_serializer(data=request.data)
        s.is_valid(raise_exception=True)
        try:
            RefreshToken(s.validated_data["refresh"]).blacklist()
        except TokenError:
            return Response({"detail": "Invalid or expired token."}, status=status.HTTP_400_BAD_REQUEST)
        return Response(status=status.HTTP_205_RESET_CONTENT)


class MeView(APIView):
    """GET your profile, PATCH to update it (multipart for avatar)."""

    permission_classes = [IsAuthenticated]

    @extend_schema(responses=UserSerializer)
    def get(self, request):
        return Response(UserSerializer(request.user, context={"request": request}).data)

    @extend_schema(request=ProfileUpdateSerializer, responses=UserSerializer)
    def patch(self, request):
        s = ProfileUpdateSerializer(request.user, data=request.data, partial=True)
        s.is_valid(raise_exception=True)
        s.save()
        return Response(UserSerializer(request.user, context={"request": request}).data)


class MyIdCardView(generics.GenericAPIView):
    """Upload both sides of your government ID card (multipart).

    Allowed while the account has no ID card yet, or is not approved yet
    (e.g. to send clearer photos). After an upload, an admin reviews the
    account again before it can order or list products.
    """

    serializer_class = IdCardUploadSerializer

    @extend_schema(responses=UserSerializer)
    def post(self, request):
        user = request.user
        if user.is_admin_role:
            return Response({"detail": "Admins do not need an ID card."}, status=400)
        if user.has_id_card and user.is_approved:
            return Response(
                {"detail": "Your ID card is already verified. Contact support to change it."},
                status=400,
            )
        s = self.get_serializer(data=request.data)
        s.is_valid(raise_exception=True)
        old = [f.name for f in (user.id_card_front, user.id_card_back) if f]
        user.id_card_front = s.validated_data["id_card_front"]
        user.id_card_back = s.validated_data["id_card_back"]
        user.is_approved = not needs_approval(user.role)
        user.save(update_fields=["id_card_front", "id_card_back", "is_approved"])
        for name in old:
            user.id_card_front.storage.delete(name)
        from rentals.models import notify  # avoid an import cycle at load time
        for admin in User.objects.filter(role=User.Role.ADMIN, is_active=True):
            notify(admin, "ID card to review",
                   f"{user.full_name} ({user.get_role_display().lower()}) uploaded an ID card.")
        return Response(UserSerializer(user, context={"request": request}).data)


class ChangePasswordView(generics.GenericAPIView):
    serializer_class = ChangePasswordSerializer

    def post(self, request):
        s = self.get_serializer(data=request.data)
        s.is_valid(raise_exception=True)
        request.user.set_password(s.validated_data["new_password"])
        request.user.save(update_fields=["password"])
        update_session_auth_hash(request, request.user)
        return Response({"detail": "Password changed."})


class AdminUserViewSet(viewsets.ModelViewSet):
    """Admin: manage every user (renters, customers, other admins)."""

    permission_classes = [IsAdminRole]
    serializer_class = AdminUserSerializer
    filterset_fields = ["role", "is_active", "is_approved", "city"]
    search_fields = ["email", "full_name", "phone"]
    ordering_fields = ["date_joined", "full_name", "email"]

    def get_queryset(self):
        return User.objects.annotate(
            product_count=Count("products", distinct=True),
            order_count=Count("orders", distinct=True) + Count("received_orders", distinct=True),
        ).order_by("-date_joined")

    def destroy(self, request, *args, **kwargs):
        if self.get_object() == request.user:
            return Response({"detail": "You cannot delete yourself."}, status=400)
        try:
            return super().destroy(request, *args, **kwargs)
        except ProtectedError:
            return Response(
                {"detail": "This user has orders, so they cannot be deleted. Block them instead."},
                status=400,
            )

    def _set(self, request, **fields):
        user = self.get_object()
        if user == request.user and fields.get("is_active") is False:
            return Response({"detail": "You cannot block yourself."}, status=400)
        for k, v in fields.items():
            setattr(user, k, v)
        user.save(update_fields=list(fields))
        return Response(self.get_serializer(user).data)

    @action(detail=True, methods=["get"], url_path=r"id-card/(?P<side>front|back)")
    def id_card(self, request, pk=None, side=None):
        """The user's ID card photo (front or back). Admins only, never cached."""
        user = self.get_object()
        f = user.id_card_front if side == "front" else user.id_card_back
        if not f:
            return Response({"detail": "This user has not uploaded an ID card."}, status=404)
        try:
            handle = f.open("rb")
        except FileNotFoundError:
            return Response({"detail": "The ID card file is missing on the server."}, status=404)
        response = FileResponse(
            handle, content_type=mimetypes.guess_type(f.name)[0] or "application/octet-stream",
        )
        response["Cache-Control"] = "private, no-store"
        response["X-Content-Type-Options"] = "nosniff"
        return response

    @action(detail=True, methods=["post"])
    def approve(self, request, pk=None):
        user = self.get_object()
        if not user.is_admin_role and not user.has_id_card:
            return Response(
                {"detail": "This user has not uploaded an ID card yet, so they cannot be approved."},
                status=400,
            )
        return self._set(request, is_approved=True)

    @action(detail=True, methods=["post"])
    def unapprove(self, request, pk=None):
        return self._set(request, is_approved=False)

    @action(detail=True, methods=["post"])
    def block(self, request, pk=None):
        return self._set(request, is_active=False)

    @action(detail=True, methods=["post"])
    def unblock(self, request, pk=None):
        return self._set(request, is_active=True)
