
from rest_framework import serializers
from .models import Telemetry, Alert, ShepherdLocation, Animal


class TelemetrySerializer(serializers.ModelSerializer):
    class Meta:
        model = Telemetry
        fields = [
            'id', 'tracker_id', 'ts', 'lat', 'lon',
            'speed', 'activity', 'battery', 'created_at'
        ]
        read_only_fields = ['id', 'created_at']


class AlertSerializer(serializers.ModelSerializer):
    class Meta:
        model = Alert
        fields = [
            'id', 'tracker_id', 'alert_type', 'severity',
            'message', 'lat', 'lon', 'ts', 'created_at'
        ]
        read_only_fields = ['id', 'created_at']


class ShepherdLocationSerializer(serializers.ModelSerializer):
    username = serializers.CharField(
        source='shepherd.username',
        read_only=True
    )

    class Meta:
        model = ShepherdLocation
        fields = [
            'username',
            'lat',
            'lon',
            'accuracy',
            'speed',
            'recorded_at',
            'updated_at',
        ]
        read_only_fields = ['username', 'updated_at']


class AnimalSerializer(serializers.ModelSerializer):
    class Meta:
        model = Animal
        fields = [
            'id', 'name', 'tag_number', 'species', 'breed', 'sex',
            'birth_date', 'weight_kg', 'status', 'tracker_id', 'notes',
            'created_at', 'updated_at',
        ]
        read_only_fields = ['id', 'created_at', 'updated_at']

    def validate_name(self, value):
        value = value.strip()
        if not value:
            raise serializers.ValidationError('Please enter a name.')
        return value

    def validate_tag_number(self, value):
        value = value.strip()
        if not value:
            raise serializers.ValidationError('Please enter a tag number.')
        return value

    def validate_weight_kg(self, value):
        if value is not None and value <= 0:
            raise serializers.ValidationError('Weight must be positive.')
        return value

    def validate_birth_date(self, value):
        from django.utils import timezone
        if value is not None and value > timezone.localdate():
            raise serializers.ValidationError(
                'Birth date cannot be in the future.'
            )
        return value

    
    def validate(self, attrs):
        request = self.context.get('request')
        owner = self.context.get('owner') or (
            request.user if request else None
        )

        # Check unique animal tag per owner.
        tag = attrs.get('tag_number')

        if owner is not None and tag is not None:
            clash = Animal.objects.filter(
                owner=owner,
                tag_number=tag,
            )
            if self.instance is not None:
                clash = clash.exclude(pk=self.instance.pk)

            if clash.exists():
                raise serializers.ValidationError({
                    'tag_number': 'This tag number is already used.'
                })

        # GPS tracker is mandatory when creating an animal.
        tracker = attrs.get('tracker_id')

        if self.instance is None and tracker is None:
            raise serializers.ValidationError({
                'tracker_id': 'Please enter a GPS tracker ID.'
            })

        if tracker is not None:
            tracker = tracker.strip()

            if not tracker:
                raise serializers.ValidationError({
                    'tracker_id': 'GPS tracker ID is required.'
                })

            attrs['tracker_id'] = tracker

            # Prevent assigning the same tracker to two animals
            # belonging to the same farm owner.
            if owner is not None:
                clash = Animal.objects.filter(
                    owner=owner,
                    tracker_id__iexact=tracker,
                )

                if self.instance is not None:
                    clash = clash.exclude(pk=self.instance.pk)

                if clash.exists():
                    raise serializers.ValidationError({
                        'tracker_id': 'This GPS tracker is already assigned.'
                    })

        return attrs

