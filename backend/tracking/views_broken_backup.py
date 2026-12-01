import os
import math
import numpy as np

from datetime import timedelta

from sklearn.cluster import DBSCAN

from django.db import models, transaction
from django.utils import timezone

from rest_framework.views import APIView
from rest_framework.response import Response
from rest_framework import status
from rest_framework.permissions import IsAuthenticated

from .ml import detect_anomaly

from accounts.models import Profile
from accounts.push_notifications import send_push_notification

from .models import (
    Telemetry,
    Alert,
    ShepherdLocation,
    Animal,
    GrazingZone,
)

from .serializers import (
    TelemetrySerializer,
    AlertSerializer,
    ShepherdLocationSerializer,
    AnimalSerializer,
)


def calculate_distance_meters(lat1, lon1, lat2, lon2):
    R = 6371000.0
    phi1, phi2 = math.radians(lat1), math.radians(lat2)
    delta_phi = math.radians(lat2 - lat1)
    delta_lambda = math.radians(lon2 - lon1)
    a = (
        math.sin(delta_phi / 2.0) ** 2
        + math.cos(phi1)
        * math.cos(phi2)
        * math.sin(delta_lambda / 2.0) ** 2
    )
    c = 2.0 * math.atan2(math.sqrt(a), math.sqrt(1.0 - a))
    return R * c


def check_anomalies(data):
    alerts = []

    tid = data['tracker_id']
    ts = data['ts']
    lat = data['lat']
    lon = data['lon']

    speed = data.get('speed')
    activity = data.get('activity')
    battery = data.get('battery')

    # Keep valid zero values; use defaults only for missing values.
    speed = 0.0 if speed is None else float(speed)
    activity = 0.0 if activity is None else float(activity)
    battery = 100.0 if battery is None else float(battery)

    # --------------------------------------------------
    # 1. Identify the animal and its unique farm owner.
    # --------------------------------------------------
    owner_ids = list(
        Animal.objects.filter(
            tracker_id=tid
        ).values_list(
            'owner_id', flat=True
        ).distinct()[:2]
    )

    animal = None

    if len(owner_ids) == 1:
        animal = (
            Animal.objects.filter(
                tracker_id=tid,
                owner_id=owner_ids[0]
            )
            .select_related('owner')
            .first()
        )

    # --------------------------------------------------
    # 2. Geofencing using the owner's active DBSCAN zones.
    # --------------------------------------------------
    if animal is not None:
        
        animals = Animal.objects.filter(owner=farm_owner)

        species = request.query_params.get('species')
        if species:
            animals = animals.filter(species=species.upper())

        animal_status = request.query_params.get('status')
        if animal_status:
            animals = animals.filter(status=animal_status.upper())

        return Response(
            AnimalSerializer(animals, many=True).data,
            status=status.HTTP_200_OK,
        )

    def post(self, request):
        farm_owner, is_owner = get_farm_owner(request.user)

        if not is_owner:
            return Response(
                {'error': 'Only farm owners can add animals.'},
                status=status.HTTP_403_FORBIDDEN,
            )

        serializer = AnimalSerializer(
            data=request.data,
            context={'request': request, 'owner': farm_owner},
        )
        serializer.is_valid(raise_exception=True)
        serializer.save(owner=farm_owner)

        return Response(
            serializer.data,
            status=status.HTTP_201_CREATED
        )


class AnimalDetailView(APIView):
    permission_classes = [IsAuthenticated]

    def _get_animal(self, request, pk):
        farm_owner, is_owner = get_farm_owner(request.user)

        if farm_owner is None:
            return None, False

        animal = Animal.objects.filter(
            owner=farm_owner,
            pk=pk
        ).first()

        return animal, is_owner

    def get(self, request, pk):
        animal, _ = self._get_animal(request, pk)

        if animal is None:
            return Response(
                {'error': 'Animal not found.'},
                status=status.HTTP_404_NOT_FOUND,
            )

        return Response(AnimalSerializer(animal).data)

    def _update(self, request, pk, partial):
        animal, is_owner = self._get_animal(request, pk)

        if animal is None:
            return Response(
                {'error': 'Animal not found.'},
                status=status.HTTP_404_NOT_FOUND,
            )

        if not is_owner:
            return Response(
                {'error': 'Only farm owners can edit animals.'},
                status=status.HTTP_403_FORBIDDEN,
            )

        serializer = AnimalSerializer(
            animal,
            data=request.data,
            partial=partial,
            context={'request': request, 'owner': animal.owner},
        )
        serializer.is_valid(raise_exception=True)
        serializer.save()

        return Response(serializer.data)

    def put(self, request, pk):
        return self._update(request, pk, partial=False)

    def patch(self, request, pk):
        return self._update(request, pk, partial=True)

    def delete(self, request, pk):
        animal, is_owner = self._get_animal(request, pk)

        if animal is None:
            return Response(
                {'error': 'Animal not found.'},
                status=status.HTTP_404_NOT_FOUND,
            )

        if not is_owner:
            return Response(
                {'error': 'Only farm owners can delete animals.'},
                status=status.HTTP_403_FORBIDDEN,
            )

        animal.delete()
        return Response(status=status.HTTP_204_NO_CONTENT)
