from django.urls import path
from . import views
# Under /api/chat/: the page itself is the Vue frontend's /chat
urlpatterns = [
    path("ask", views.ask, name="chat_ask"),
    path("recent", views.recent, name="chat_recent")
]
