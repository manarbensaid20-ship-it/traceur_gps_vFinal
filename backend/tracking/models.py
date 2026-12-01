from django.conf import settings
from django.db import models


class Telemetry(models.Model):
    tracker_id = models.CharField(max_length=32, db_index=True)
    ts = models.DateTimeField(db_index=True)
    lat = models.FloatField()
    lon = models.FloatField()
    speed = models.FloatField(null=True, blank=True)
    activity = models.FloatField(null=True, blank=True)
    battery = models.FloatField(null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        db_table = 'telemetry'
        managed = False
        ordering = ['-ts']


class Alert(models.Model):
    tracker_id = models.CharField(max_length=32, db_index=True)
    alert_type = models.CharField(max_length=32)
    severity = models.CharField(max_length=16)
    message = models.TextField()
    lat = models.FloatField(null=True, blank=True)
    lon = models.FloatField(null=True, blank=True)
    ts = models.DateTimeField()
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        db_table = 'alerts'
        managed = False
        ordering = ['-created_at']


class ShepherdLocation(models.Model):
    shepherd = models.OneToOneField(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name='latest_shepherd_location',
    )
    lat = models.FloatField()
    lon = models.FloatField()
    accuracy = models.FloatField(null=True, blank=True)
    speed = models.FloatField(null=True, blank=True)
    recorded_at = models.DateTimeField()
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ['-updated_at']

    def __str__(self):
        return f'{self.shepherd.username} - {self.recorded_at}'


class Animal(models.Model):
    """An animal of the farm, owned by a farm owner."""

    class Species(models.TextChoices):
        COW = 'COW', 'Cow'
        SHEEP = 'SHEEP', 'Sheep'
        GOAT = 'GOAT', 'Goat'
        HORSE = 'HORSE', 'Horse'
        OTHER = 'OTHER', 'Other'

    class Sex(models.TextChoices):
        FEMALE = 'F', 'Female'
        MALE = 'M', 'Male'

    class Status(models.TextChoices):
        HEALTHY = 'HEALTHY', 'Healthy'
        PREGNANT = 'PREGNANT', 'Pregnant'
        UNDER_TREATMENT = 'UNDER_TREATMENT', 'Under treatment'
        SICK = 'SICK', 'Sick'

    owner = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name='animals',
    )
    name = models.CharField(max_length=80)
    tag_number = models.CharField(max_length=40)
    species = models.CharField(
        max_length=10, choices=Species.choices, default=Species.COW
    )
    breed = models.CharField(max_length=80, blank=True, default='')
    sex = models.CharField(
        max_length=1, choices=Sex.choices, default=Sex.FEMALE
    )
    birth_date = models.DateField(null=True, blank=True)
    weight_kg = models.FloatField(null=True, blank=True)
    status = models.CharField(
        max_length=20, choices=Status.choices, default=Status.HEALTHY
    )
    # Optional link with a GPS tracker (same id as Telemetry.tracker_id).
    tracker_id = models.CharField(max_length=32, blank=True, default='')
    notes = models.TextField(blank=True, default='')
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ['name', 'id']
        constraints = [
            models.UniqueConstraint(
                fields=['owner', 'tag_number'],
                name='unique_animal_tag_per_owner',
            ),
        ]

    def __str__(self):
        return f'{self.name} ({self.tag_number})'


class GrazingZone(models.Model):
    """Circular grazing zone detected automatically (DBSCAN) for a farm owner."""

    owner = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name='grazing_zones',
    )
    name = models.CharField(max_length=120)
    center_lat = models.FloatField()
    center_lon = models.FloatField()
    radius_m = models.FloatField()
    point_count = models.PositiveIntegerField(default=0)
    is_active = models.BooleanField(default=True, db_index=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ['name', 'id']

    def __str__(self):
        return f'{self.name} ({self.radius_m:.0f} m)'