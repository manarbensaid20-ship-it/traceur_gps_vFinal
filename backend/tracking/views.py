import hmac
import math
import os
from datetime import timedelta

import numpy as np
from sklearn.cluster import DBSCAN

from django.conf import settings
from django.core.cache import cache
from django.db import transaction
from django.utils import timezone

from rest_framework.views import APIView
from rest_framework.response import Response
from rest_framework import status
from rest_framework.permissions import AllowAny, IsAuthenticated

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


# DBSCAN parameters. Coordinates are converted to radians because
# DBSCAN uses the haversine metric.
DBSCAN_EPS_METERS = 150.0
DBSCAN_MIN_SAMPLES = 5
EARTH_RADIUS_METERS = 6371000.0

# Alert thresholds; adjust them to the actual tracker units if needed.
RUSH_SPEED_THRESHOLD = 15.0
LOW_BATTERY_THRESHOLD = 20.0
ALERT_DEDUPE_MINUTES = 15


def calculate_distance_meters(lat1, lon1, lat2, lon2):
    """Return the great-circle distance between two GPS coordinates."""
    phi1, phi2 = math.radians(lat1), math.radians(lat2)
    d_phi = math.radians(lat2 - lat1)
    d_lambda = math.radians(lon2 - lon1)
    a = (
        math.sin(d_phi / 2.0) ** 2
        + math.cos(phi1) * math.cos(phi2)
        * math.sin(d_lambda / 2.0) ** 2
    )
    return 2.0 * EARTH_RADIUS_METERS * math.asin(math.sqrt(a))


def get_farm_owner(user):
    """Resolve an owner account for either an owner or their shepherd."""
    try:
        profile = Profile.objects.select_related('owner').get(user=user)
    except Profile.DoesNotExist:
        return None, False

    if profile.role == Profile.Role.OWNER:
        return user, True

    if profile.role == Profile.Role.SHEPHERD and profile.owner_id:
        return profile.owner, False

    return None, False


def _notify_owner_and_shepherds(owner, title, body, payload):
    """Send an alert only to the animal owner's account and shepherds."""
    recipients = [owner]
    shepherd_ids = Profile.objects.filter(
        role=Profile.Role.SHEPHERD,
        owner=owner,
    ).values_list('user_id', flat=True)

    from django.contrib.auth import get_user_model
    User = get_user_model()
    recipients.extend(User.objects.filter(id__in=shepherd_ids))

    # Avoid sending twice if data contains duplicate user references.
    sent_ids = set()
    for recipient in recipients:
        if recipient.pk in sent_ids:
            continue
        sent_ids.add(recipient.pk)
        try:
            send_push_notification(
                recipient,
                title,
                body,
                data=payload,
            )
        except Exception:
            # Push delivery must not cause telemetry ingestion to fail.
            pass


def _create_alert_if_new(
    tracker_id,
    alert_type,
    severity,
    message,
    lat,
    lon,
    ts,
    owner=None,
):
    """Create one alert per tracker/type within the deduplication window."""
    cutoff = timezone.now() - timedelta(minutes=ALERT_DEDUPE_MINUTES)
    exists = Alert.objects.filter(
        tracker_id=tracker_id,
        alert_type=alert_type,
        created_at__gte=cutoff,
    ).exists()

    if exists:
        return None

    alert = Alert.objects.create(
        tracker_id=tracker_id,
        alert_type=alert_type,
        severity=severity,
        message=message,
        lat=lat,
        lon=lon,
        ts=ts,
    )

    if owner is not None:
        _notify_owner_and_shepherds(
            owner,
            f'Livestock alert: {alert_type}',
            message,
            {
                'type': alert_type,
                'tracker_id': tracker_id,
                'alert_id': alert.pk,
            },
        )
    return alert


def check_anomalies(data):
    """
    Check geofence and simple telemetry rules for one reading.
    Isolation Forest is deliberately not used to generate grazing zones.
    """
    tracker_id = data['tracker_id']
    ts = data['ts']
    lat = float(data['lat'])
    lon = float(data['lon'])

    speed_value = data.get('speed')
    activity_value = data.get('activity')
    battery_value = data.get('battery')

    speed = 0.0 if speed_value is None else float(speed_value)
    activity = 0.0 if activity_value is None else float(activity_value)
    battery = None if battery_value is None else float(battery_value)

    # Only use a tracker if it is assigned unambiguously to one farm owner.
    owner_ids = list(
        Animal.objects.filter(
            tracker_id=tracker_id
        ).values_list('owner_id', flat=True).distinct()[:2]
    )

    animal = None
    if len(owner_ids) == 1:
        animal = Animal.objects.select_related('owner').filter(
            tracker_id=tracker_id,
            owner_id=owner_ids[0],
        ).first()

    if animal is None:
        return []

    created_alerts = []
    owner = animal.owner

    # Make sure zones exist so the geofence works without the app open.
    ensure_zones_for_geofence(owner)

    # Geofence: a point is inside if it falls within at least one active
    # automatically generated grazing zone belonging to this owner.
    zones = GrazingZone.objects.filter(owner=owner, is_active=True)
    if zones.exists():
        inside_any_zone = any(
            calculate_distance_meters(
                lat, lon, zone.center_lat, zone.center_lon
            ) <= zone.radius_m
            for zone in zones
        )
        if not inside_any_zone:
            alert = _create_alert_if_new(
                tracker_id,
                'ESCAPE',
                'HIGH',
                f'{animal.name} is outside all registered grazing zones.',
                lat, lon, ts, owner,
            )
            if alert:
                created_alerts.append(alert)

    # Behavioural rules. These are single-reading thresholds, so production
    # deployments may add persistence/hysteresis to reduce false positives.
    if speed > RUSH_SPEED_THRESHOLD:
        alert = _create_alert_if_new(
            tracker_id,
            'RUSH',
            'MEDIUM',
            f'{animal.name} is moving unusually fast ({speed:.1f}).',
            lat, lon, ts, owner,
        )
        if alert:
            created_alerts.append(alert)

    if speed <= 0.1 and activity <= 0.1:
        alert = _create_alert_if_new(
            tracker_id,
            'STILL',
            'LOW',
            f'{animal.name} has reported no movement or activity.',
            lat, lon, ts, owner,
        )
        if alert:
            created_alerts.append(alert)

    if battery is not None and battery <= LOW_BATTERY_THRESHOLD:
        alert = _create_alert_if_new(
            tracker_id,
            'LOW_BATTERY',
            'MEDIUM',
            f'{animal.name} tracker battery is low ({battery:.1f}%).',
            lat, lon, ts, owner,
        )
        if alert:
            created_alerts.append(alert)

    return created_alerts


class HealthCheckView(APIView):
    permission_classes = [AllowAny]

    def get(self, request):
        return Response({
            'status': 'ok',
            'service': 'tracking',
            'timestamp': timezone.now(),
        })


class IngestTelemetryView(APIView):
    """Receive telemetry from the MQTT/Node-RED bridge using an API key."""
    permission_classes = [AllowAny]
    authentication_classes = []

    def post(self, request):
        expected_key = (
            os.getenv('INGEST_API_KEY')
            or getattr(settings, 'INGEST_API_KEY', '')
        )
        supplied_key = request.headers.get('X-API-Key', '')

        if not expected_key or not supplied_key or not hmac.compare_digest(
            str(supplied_key), str(expected_key)
        ):
            return Response(
                {'error': 'Invalid or missing API key.'},
                status=status.HTTP_401_UNAUTHORIZED,
            )

        serializer = TelemetrySerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        telemetry = serializer.save()

        try:
            check_anomalies(serializer.data)
        except Exception:
            # Do not reject a valid telemetry record because an alert or
            # push-notification subsystem temporarily failed.
            import logging
            logging.getLogger(__name__).exception(
                'Anomaly processing failed for tracker %s',
                telemetry.tracker_id,
            )

        return Response(
            TelemetrySerializer(telemetry).data,
            status=status.HTTP_201_CREATED,
        )


class LatestPositionsView(APIView):
    permission_classes = [IsAuthenticated]

    def get(self, request):
        farm_owner, _ = get_farm_owner(request.user)
        if farm_owner is None:
            return Response(
                {'error': 'Farm account not found.'},
                status=status.HTTP_403_FORBIDDEN,
            )

        tracker_ids = list(
            Animal.objects.filter(
                owner=farm_owner
            ).exclude(
                tracker_id=''
            ).values_list('tracker_id', flat=True)
        )

        if not tracker_ids:
            return Response([], status=status.HTTP_200_OK)

        # PostgreSQL DISTINCT ON: latest telemetry row per tracker.
        latest = (
            Telemetry.objects.filter(tracker_id__in=tracker_ids)
            .order_by('tracker_id', '-ts')
            .distinct('tracker_id')
        )
        return Response(
            TelemetrySerializer(latest, many=True).data,
            status=status.HTTP_200_OK,
        )


class AlertsListView(APIView):
    permission_classes = [IsAuthenticated]

    def get(self, request):
        farm_owner, _ = get_farm_owner(request.user)
        if farm_owner is None:
            return Response(
                {'error': 'Farm account not found.'},
                status=status.HTTP_403_FORBIDDEN,
            )

        tracker_ids = Animal.objects.filter(
            owner=farm_owner
        ).exclude(tracker_id='').values_list('tracker_id', flat=True)

        alerts = Alert.objects.filter(
            tracker_id__in=tracker_ids
        ).order_by('-created_at')

        limit = request.query_params.get('limit')
        if limit:
            try:
                alerts = alerts[:max(1, min(int(limit), 200))]
            except (TypeError, ValueError):
                return Response(
                    {'error': 'limit must be an integer.'},
                    status=status.HTTP_400_BAD_REQUEST,
                )

        return Response(
            AlertSerializer(alerts, many=True).data,
            status=status.HTTP_200_OK,
        )


ZONE_REFRESH_MINUTES = 10
ZONE_AUTODETECT_GATE_SECONDS = 60


def _serialize_zone(zone, index):
    return {
        'id': zone.id,
        'cluster_id': index,
        'label': zone.name,
        'center_lat': zone.center_lat,
        'center_lon': zone.center_lon,
        'radius_m': zone.radius_m,
        'point_count': zone.point_count,
    }


def detect_zones_for_owner(owner):
    """
    Run DBSCAN on the owner's telemetry and store the resulting zones.

    Existing active zones are replaced only when DBSCAN finds at least one
    cluster, so the geofence never loses its zones because of a bad batch of
    readings. Returns (status, extra) where status is 'success',
    'insufficient_data' or 'no_clusters'.
    """
    tracker_ids = list(
        Animal.objects.filter(owner=owner)
        .exclude(tracker_id='')
        .values_list('tracker_id', flat=True)
    )
    if not tracker_ids:
        return 'insufficient_data', {
            'message': (
                'No animal has a tracker_id yet. Register your animals '
                'with their tracker (e.g. T001) first.'
            ),
            'points': 0,
        }

    readings = list(
        Telemetry.objects.filter(
            tracker_id__in=tracker_ids
        ).order_by('ts').values_list('lat', 'lon')
    )
    coordinates = np.asarray(readings, dtype=float).reshape(-1, 2)
    coordinates = coordinates[np.isfinite(coordinates).all(axis=1)]

    if len(coordinates) < DBSCAN_MIN_SAMPLES:
        return 'insufficient_data', {
            'message': (
                f'At least {DBSCAN_MIN_SAMPLES} GPS readings are '
                'required to detect grazing zones.'
            ),
            'points': int(len(coordinates)),
        }

    labels = DBSCAN(
        eps=DBSCAN_EPS_METERS / EARTH_RADIUS_METERS,
        min_samples=DBSCAN_MIN_SAMPLES,
        metric='haversine',
        algorithm='ball_tree',
    ).fit_predict(np.radians(coordinates))

    detected = []
    for label in sorted(set(labels)):
        if label == -1:
            continue

        cluster = coordinates[labels == label]
        center_lat = float(np.mean(cluster[:, 0]))
        center_lon = float(np.mean(cluster[:, 1]))
        distances = np.asarray([
            calculate_distance_meters(
                point[0], point[1], center_lat, center_lon
            )
            for point in cluster
        ])
        detected.append({
            'center_lat': center_lat,
            'center_lon': center_lon,
            'radius_m': max(25.0, float(np.percentile(distances, 95)) + 15.0),
            'point_count': int(len(cluster)),
        })

    extra = {
        'points': int(len(coordinates)),
        'noise_points': int(np.sum(labels == -1)),
    }

    if not detected:
        extra['message'] = (
            'GPS readings are too spread out to form a grazing zone yet.'
        )
        return 'no_clusters', extra

    with transaction.atomic():
        GrazingZone.objects.filter(
            owner=owner, is_active=True
        ).update(is_active=False)

        for index, zone in enumerate(detected, start=1):
            GrazingZone.objects.create(
                owner=owner,
                name=f'Zone de pâturage {index}',
                is_active=True,
                **zone,
            )

    return 'success', extra


def ensure_zones_for_geofence(owner):
    """
    Called while ingesting telemetry: if the owner has no active zone yet,
    try to detect one (at most once per minute) so the geofence works
    without anyone having to open the app first.
    """
    if GrazingZone.objects.filter(owner=owner, is_active=True).exists():
        return
    if not cache.add(
        f'zone-autodetect-{owner.pk}', 1, ZONE_AUTODETECT_GATE_SECONDS
    ):
        return
    detect_zones_for_owner(owner)


class DBSCANClusteringView(APIView):
    """
    Returns the owner's active grazing zones.

    Zones are stored in the database and shared with the geofence, so a
    GET no longer rewrites them every call: they are recomputed only when
    none exist, when they are older than ZONE_REFRESH_MINUTES, or when
    ?refresh=1 is passed.
    """
    permission_classes = [IsAuthenticated]

    def get(self, request):
        farm_owner, _ = get_farm_owner(request.user)
        if farm_owner is None:
            return Response(
                {'error': 'Farm account not found.'},
                status=status.HTTP_403_FORBIDDEN,
            )

        active = list(
            GrazingZone.objects.filter(owner=farm_owner, is_active=True)
        )
        stale_after = timezone.now() - timedelta(minutes=ZONE_REFRESH_MINUTES)
        needs_refresh = (
            not active
            or request.query_params.get('refresh') == '1'
            or min(z.updated_at for z in active) < stale_after
        )

        result_status = 'success'
        extra = {}
        if needs_refresh:
            result_status, extra = detect_zones_for_owner(farm_owner)
            active = list(
                GrazingZone.objects.filter(owner=farm_owner, is_active=True)
            )

        # Old zones are kept when a refresh finds nothing new.
        if active and result_status != 'success':
            result_status = 'success'

        return Response({
            'status': result_status,
            'algorithm': 'DBSCAN',
            'eps_meters': DBSCAN_EPS_METERS,
            'min_samples': DBSCAN_MIN_SAMPLES,
            'zones': [
                _serialize_zone(zone, index)
                for index, zone in enumerate(active, start=1)
            ],
            **extra,
        })


class IsolationForestAnomaliesView(APIView):
    permission_classes = [IsAuthenticated]

    def get(self, request):
        farm_owner, _ = get_farm_owner(request.user)
        if farm_owner is None:
            return Response(
                {'error': 'Farm account not found.'},
                status=status.HTTP_403_FORBIDDEN,
            )

        tracker_ids = Animal.objects.filter(
            owner=farm_owner
        ).exclude(tracker_id='').values_list('tracker_id', flat=True)

        readings = Telemetry.objects.filter(
            tracker_id__in=tracker_ids,
            speed__isnull=False,
            activity__isnull=False,
        ).order_by('-ts')[:500]

        results = []
        for reading in readings:
            try:
                result = detect_anomaly(
                    reading.speed,
                    reading.activity,
                    reading.lat,
                    reading.lon,
                )
            except FileNotFoundError as exc:
                return Response(
                    {'error': str(exc), 'results': []},
                    status=status.HTTP_503_SERVICE_UNAVAILABLE,
                )
            except Exception as exc:
                return Response(
                    {'error': f'Anomaly detection failed: {exc}'},
                    status=status.HTTP_500_INTERNAL_SERVER_ERROR,
                )

            if result.get('is_anomaly'):
                results.append({
                    'tracker_id': reading.tracker_id,
                    'ts': reading.ts,
                    'lat': reading.lat,
                    'lon': reading.lon,
                    'speed': reading.speed,
                    'activity': reading.activity,
                    **result,
                })

        return Response({
            'algorithm': 'IsolationForest',
            'count': len(results),
            'anomalies': results,
        })


class ShepherdLocationUpdateView(APIView):
    permission_classes = [IsAuthenticated]

    def post(self, request):
        try:
            profile = request.user.profile
        except Profile.DoesNotExist:
            return Response(
                {'error': 'Profile not found.'},
                status=status.HTTP_403_FORBIDDEN,
            )

        if profile.role != Profile.Role.SHEPHERD or not profile.owner_id:
            return Response(
                {'error': 'Only an assigned shepherd can update location.'},
                status=status.HTTP_403_FORBIDDEN,
            )

        serializer = ShepherdLocationSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        values = serializer.validated_data

        location, _ = ShepherdLocation.objects.update_or_create(
            shepherd=request.user,
            defaults={
                'lat': values['lat'],
                'lon': values['lon'],
                'accuracy': values.get('accuracy'),
                'speed': values.get('speed'),
                'recorded_at': values['recorded_at'],
            },
        )
        return Response(
            ShepherdLocationSerializer(location).data,
            status=status.HTTP_200_OK,
        )


class ShepherdLocationsListView(APIView):
    permission_classes = [IsAuthenticated]

    def get(self, request):
        farm_owner, _ = get_farm_owner(request.user)
        if farm_owner is None:
            return Response(
                {'error': 'Farm account not found.'},
                status=status.HTTP_403_FORBIDDEN,
            )

        shepherd_ids = Profile.objects.filter(
            role=Profile.Role.SHEPHERD,
            owner=farm_owner,
        ).values_list('user_id', flat=True)

        locations = ShepherdLocation.objects.filter(
            shepherd_id__in=shepherd_ids
        ).select_related('shepherd')

        return Response(
            ShepherdLocationSerializer(locations, many=True).data,
            status=status.HTTP_200_OK,
        )


class AnimalListCreateView(APIView):
    permission_classes = [IsAuthenticated]

    def get(self, request):
        farm_owner, _ = get_farm_owner(request.user)
        if farm_owner is None:
            return Response(
                {'error': 'Farm account not found.'},
                status=status.HTTP_403_FORBIDDEN,
            )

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
        if farm_owner is None or not is_owner:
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
            status=status.HTTP_201_CREATED,
        )


class AnimalDetailView(APIView):
    permission_classes = [IsAuthenticated]

    def _get_animal(self, request, pk):
        farm_owner, is_owner = get_farm_owner(request.user)
        if farm_owner is None:
            return None, False

        animal = Animal.objects.filter(
            owner=farm_owner,
            pk=pk,
        ).first()
        return animal, is_owner

    def get(self, request, pk):
        animal, _ = self._get_animal(request, pk)
        if animal is None:
            return Response(
                {'error': 'Animal not found.'},
                status=status.HTTP_404_NOT_FOUND,
            )
        return Response(
            AnimalSerializer(animal).data,
            status=status.HTTP_200_OK,
        )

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
        return Response(
            serializer.data,
            status=status.HTTP_200_OK,
        )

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
