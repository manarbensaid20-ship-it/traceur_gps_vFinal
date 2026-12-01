import 'package:flutter/material.dart' hide Text;

import 'l10n/app_l10n.dart';
import 'services/api_service.dart';

const Color _navy = Color(0xFF17243A);
const Color _blue = Color(0xFF3867D6);
const Color _green = Color(0xFF16865B);
const Color _red = Color(0xFFD94C4C);
const Color _amber = Color(0xFFD98A1F);
const Color _purple = Color(0xFF8058C7);
const Color _muted = Color(0xFF8290A5);
const Color _border = Color(0xFFE8EDF4);

// ============================================================
// SPECIES / STATUS DEFINITIONS
// ============================================================

class _SpeciesInfo {
  final String code;
  final String label;
  final String emoji;
  final Color color;

  const _SpeciesInfo(this.code, this.label, this.emoji, this.color);
}

const List<_SpeciesInfo> _speciesList = [
  _SpeciesInfo('COW', 'Cow', '🐄', _blue),
  _SpeciesInfo('SHEEP', 'Sheep', '🐑', _purple),
  _SpeciesInfo('GOAT', 'Goat', '🐐', _amber),
  _SpeciesInfo('HORSE', 'Horse', '🐴', _green),
  _SpeciesInfo('OTHER', 'Other', '🐾', _muted),
];

_SpeciesInfo _speciesOf(String? code) {
  return _speciesList.firstWhere(
    (s) => s.code == code,
    orElse: () => _speciesList.last,
  );
}

class _StatusInfo {
  final String code;
  final String label;
  final Color color;
  final IconData icon;

  const _StatusInfo(this.code, this.label, this.color, this.icon);
}

const List<_StatusInfo> _statusList = [
  _StatusInfo('HEALTHY', 'Healthy', _green, Icons.favorite_outline),
  _StatusInfo('PREGNANT', 'Pregnant', _purple, Icons.child_care_outlined),
  _StatusInfo(
    'UNDER_TREATMENT',
    'Under treatment',
    _amber,
    Icons.medication_outlined,
  ),
  _StatusInfo('SICK', 'Sick', _red, Icons.sick_outlined),
];

_StatusInfo _statusOf(String? code) {
  return _statusList.firstWhere(
    (s) => s.code == code,
    orElse: () => _statusList.first,
  );
}

String _formatDate(DateTime d) {
  final m = d.month.toString().padLeft(2, '0');
  final day = d.day.toString().padLeft(2, '0');
  return '${d.year}-$m-$day';
}

String _ageText(dynamic birthDate) {
  if (birthDate == null) return tr('Unknown');

  final birth = DateTime.tryParse(birthDate.toString());
  if (birth == null) return tr('Unknown');

  final now = DateTime.now();
  var months = (now.year - birth.year) * 12 + (now.month - birth.month);
  if (now.day < birth.day) months -= 1;
  if (months < 0) months = 0;

  if (months < 12) {
    return trf('{m} months', {'m': months});
  }

  final years = months ~/ 12;
  final rest = months % 12;

  if (rest == 0) {
    return trf('{y} yr', {'y': years});
  }

  return trf('{y} yr {m} mo', {'y': years, 'm': rest});
}

String _weightText(dynamic weight) {
  if (weight is num) {
    final value = weight == weight.roundToDouble()
        ? weight.toStringAsFixed(0)
        : weight.toStringAsFixed(1);
    return '$value kg';
  }
  return '—';
}

// ============================================================
// ANIMALS SCREEN
// ============================================================

class AnimalsScreen extends StatefulWidget {
  final ApiService apiService;

  /// Only farm owners can add, edit and delete animals.
  final bool canEdit;

  const AnimalsScreen({
    super.key,
    required this.apiService,
    required this.canEdit,
  });

  @override
  State<AnimalsScreen> createState() => _AnimalsScreenState();
}

class _AnimalsScreenState extends State<AnimalsScreen> {
  List<Map<String, dynamic>> animals = [];

  bool loading = true;
  bool refreshing = false;
  String? error;

  String query = '';
  String? speciesFilter;

  @override
  void initState() {
    super.initState();
    loadAnimals();
  }

  Future<void> loadAnimals() async {
    if (refreshing) return;

    refreshing = true;

    if (mounted) {
      setState(() {
        loading = animals.isEmpty;
        error = null;
      });
    }

    try {
      final data = await widget.apiService.get('/api/animals/');

      if (!mounted) return;

      if (data is! List) {
        throw Exception('Unexpected server response.');
      }

      setState(() {
        animals = data
            .map((item) => Map<String, dynamic>.from(item as Map))
            .toList();
        loading = false;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        error = e.toString().replaceFirst('Exception: ', '');
        loading = false;
      });
    } finally {
      refreshing = false;
    }
  }

  List<Map<String, dynamic>> get filtered {
    final q = query.trim().toLowerCase();

    return animals.where((a) {
      if (speciesFilter != null && a['species'] != speciesFilter) {
        return false;
      }

      if (q.isEmpty) return true;

      final haystack = [
        a['name'],
        a['tag_number'],
        a['breed'],
        a['tracker_id'],
      ].map((v) => (v ?? '').toString().toLowerCase()).join(' ');

      return haystack.contains(q);
    }).toList();
  }

  // ----------------------------------------------------------
  // Actions
  // ----------------------------------------------------------

  Future<void> openForm([Map<String, dynamic>? animal]) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      constraints: const BoxConstraints(maxWidth: 620),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _AnimalFormSheet(
        apiService: widget.apiService,
        animal: animal,
      ),
    );

    if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(animal == null ? 'Animal added.' : 'Animal updated.'),
          backgroundColor: _green,
        ),
      );
      await loadAnimals();
    }
  }

  Future<void> deleteAnimal(Map<String, dynamic> animal) async {
    final name = animal['name']?.toString() ?? '';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete animal?'),
        content: Text(
          trf(
            'Are you sure you want to delete {name}? '
            'This cannot be undone.',
            {'name': name},
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: _red,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    try {
      await widget.apiService.delete('/api/animals/${animal['id']}/');

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Animal deleted.')),
      );

      await loadAnimals();
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            trf('Could not delete animal: {error}', {
              'error': tr(e.toString().replaceFirst('Exception: ', '')),
            }),
          ),
          backgroundColor: _red,
        ),
      );
    }
  }

  void showDetails(Map<String, dynamic> animal) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      constraints: const BoxConstraints(maxWidth: 620),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => _AnimalDetailSheet(
        animal: animal,
        canEdit: widget.canEdit,
        onEdit: () {
          Navigator.pop(sheetContext);
          openForm(animal);
        },
        onDelete: () {
          Navigator.pop(sheetContext);
          deleteAnimal(animal);
        },
      ),
    );
  }

  // ----------------------------------------------------------
  // Build
  // ----------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 600;

    return Stack(
      fit: StackFit.expand,
      children: [
        RefreshIndicator(
          onRefresh: loadAnimals,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(
              compact ? 16 : 28,
              compact ? 18 : 28,
              compact ? 16 : 28,
              96,
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1300),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildHeader(compact),
                    const SizedBox(height: 22),
                    if (!loading && error == null) ...[
                      _buildStats(),
                      const SizedBox(height: 22),
                      _buildToolbar(),
                      const SizedBox(height: 18),
                    ],
                    _buildBody(),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (widget.canEdit && !loading && error == null)
          PositionedDirectional(
            end: compact ? 16 : 28,
            bottom: compact ? 16 : 24,
            child: FloatingActionButton.extended(
              onPressed: () => openForm(),
              backgroundColor: _blue,
              foregroundColor: Colors.white,
              elevation: 2,
              icon: const Icon(Icons.add),
              label: const Text('Add animal'),
            ),
          ),
      ],
    );
  }

  Widget _buildHeader(bool compact) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Animal Management',
                style: TextStyle(
                  color: _navy,
                  fontSize: compact ? 24 : 28,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.8,
                ),
              ),
              const SizedBox(height: 7),
              Text(
                widget.canEdit
                    ? 'Register, track and care for every animal of your farm.'
                    : 'Animals of the farm you work for (read only).',
                style: const TextStyle(color: _muted, fontSize: 13),
              ),
            ],
          ),
        ),
        IconButton(
          onPressed: refreshing ? null : loadAnimals,
          tooltip: tr('Refresh'),
          icon: const Icon(Icons.refresh_rounded, color: _navy),
        ),
      ],
    );
  }

  Widget _buildStats() {
    final healthy = animals.where((a) => a['status'] == 'HEALTHY').length;
    final pregnant = animals.where((a) => a['status'] == 'PREGNANT').length;
    final attention = animals
        .where(
          (a) => a['status'] == 'SICK' || a['status'] == 'UNDER_TREATMENT',
        )
        .length;

    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 900 ? 4 : 2;
        const spacing = 12.0;
        final width =
            (constraints.maxWidth - spacing * (columns - 1)) / columns;

        Widget stat(String title, int value, IconData icon, Color color) {
          return SizedBox(
            width: width,
            child: _StatCard(
              title: title,
              value: '$value',
              icon: icon,
              color: color,
            ),
          );
        }

        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            stat('TOTAL ANIMALS', animals.length, Icons.pets, _blue),
            stat('HEALTHY', healthy, Icons.favorite_outline, _green),
            stat('PREGNANT', pregnant, Icons.child_care_outlined, _purple),
            stat(
              'NEED ATTENTION',
              attention,
              Icons.warning_amber_rounded,
              attention > 0 ? _red : _muted,
            ),
          ],
        );
      },
    );
  }

  Widget _buildToolbar() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          onChanged: (value) => setState(() => query = value),
          decoration: InputDecoration(
            hintText: tr('Search by name, tag, breed or tracker'),
            hintStyle: const TextStyle(color: _muted, fontSize: 13),
            prefixIcon: const Icon(Icons.search, color: _muted),
            filled: true,
            fillColor: Colors.white,
            contentPadding: const EdgeInsets.symmetric(vertical: 14),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: _border),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: _border),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: _blue, width: 1.4),
            ),
          ),
        ),
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _filterChip(null, 'All', null),
              for (final s in _speciesList)
                _filterChip(s.code, s.label, s.emoji),
            ],
          ),
        ),
      ],
    );
  }

  Widget _filterChip(String? code, String label, String? emoji) {
    final selected = speciesFilter == code;

    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 8),
      child: ChoiceChip(
        selected: selected,
        showCheckmark: false,
        onSelected: (_) => setState(() => speciesFilter = code),
        backgroundColor: Colors.white,
        selectedColor: _blue.withValues(alpha: 0.12),
        side: BorderSide(color: selected ? _blue : _border),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
        label: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (emoji != null) ...[
              Text.raw(emoji, style: const TextStyle(fontSize: 14)),
              const SizedBox(width: 6),
            ],
            Text(
              label,
              style: TextStyle(
                color: selected ? _blue : _navy,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (loading) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(48),
          child: CircularProgressIndicator(),
        ),
      );
    }

    if (error != null) {
      return _MessageCard(
        icon: Icons.cloud_off_outlined,
        title: 'Unable to load animals',
        message: error!,
        onRetry: loadAnimals,
      );
    }

    if (animals.isEmpty) {
      return _MessageCard(
        icon: Icons.pets_outlined,
        title: 'No animals yet',
        message: widget.canEdit
            ? 'Add your first animal with the Add animal button.'
            : 'The farm owner has not registered any animal yet.',
        onRetry: loadAnimals,
      );
    }

    final list = filtered;

    if (list.isEmpty) {
      return const _MessageCard(
        icon: Icons.search_off,
        title: 'No animal matches your search.',
        message: 'Try another name, tag number or species.',
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final columns = width >= 1000 ? 3 : (width >= 640 ? 2 : 1);
        const gap = 14.0;
        final cardWidth = (width - gap * (columns - 1)) / columns;

        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final animal in list)
              SizedBox(
                width: cardWidth,
                child: _AnimalCard(
                  animal: animal,
                  canEdit: widget.canEdit,
                  onTap: () => showDetails(animal),
                  onEdit: () => openForm(animal),
                  onDelete: () => deleteAnimal(animal),
                ),
              ),
          ],
        );
      },
    );
  }
}

// ============================================================
// SMALL WIDGETS
// ============================================================

class _StatCard extends StatelessWidget {
  final String title;
  final String value;
  final IconData icon;
  final Color color;

  const _StatCard({
    required this.title,
    required this.value,
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _border),
      ),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(11),
            ),
            child: Icon(icon, color: color, size: 21),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.raw(
                  value,
                  style: const TextStyle(
                    color: _navy,
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.5,
                    height: 1.1,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: _muted,
                    fontSize: 9.5,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.6,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  final _StatusInfo status;

  const _StatusPill(this.status);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: status.color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(status.icon, size: 12, color: status.color),
          const SizedBox(width: 5),
          Text(
            status.label,
            style: TextStyle(
              color: status.color,
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

class _SpeciesAvatar extends StatelessWidget {
  final _SpeciesInfo species;
  final double size;

  const _SpeciesAvatar(this.species, {this.size = 50});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: species.color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(size * 0.3),
        border: Border.all(color: species.color.withValues(alpha: 0.22)),
      ),
      child: Text.raw(species.emoji, style: TextStyle(fontSize: size * 0.5)),
    );
  }
}

class _MessageCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final VoidCallback? onRetry;

  const _MessageCard({
    required this.icon,
    required this.title,
    required this.message,
    this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(32),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: _border),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        children: [
          Icon(icon, color: _muted, size: 38),
          const SizedBox(height: 12),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: _navy,
              fontWeight: FontWeight.bold,
              fontSize: 15,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(color: _muted, fontSize: 12),
          ),
          if (onRetry != null) ...[
            const SizedBox(height: 14),
            TextButton(onPressed: onRetry, child: const Text('Retry')),
          ],
        ],
      ),
    );
  }
}

// ============================================================
// ANIMAL CARD
// ============================================================

class _AnimalCard extends StatelessWidget {
  final Map<String, dynamic> animal;
  final bool canEdit;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const _AnimalCard({
    required this.animal,
    required this.canEdit,
    required this.onTap,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final species = _speciesOf(animal['species']?.toString());
    final status = _statusOf(animal['status']?.toString());
    final breed = (animal['breed'] ?? '').toString();
    final tracker = (animal['tracker_id'] ?? '').toString();
    final female = animal['sex'] == 'F';

    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  _SpeciesAvatar(species),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text.raw(
                          '${animal['name'] ?? ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: _navy,
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            const Icon(
                              Icons.sell_outlined,
                              size: 12,
                              color: _muted,
                            ),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text.raw(
                                '${animal['tag_number'] ?? ''}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: _muted,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (canEdit)
                    PopupMenuButton<String>(
                      icon: const Icon(Icons.more_vert, color: _muted),
                      onSelected: (value) {
                        if (value == 'edit') onEdit();
                        if (value == 'delete') onDelete();
                      },
                      itemBuilder: (context) => const [
                        PopupMenuItem<String>(
                          value: 'edit',
                          child: Row(
                            children: [
                              Icon(Icons.edit_outlined, size: 18),
                              SizedBox(width: 10),
                              Text('Edit'),
                            ],
                          ),
                        ),
                        PopupMenuItem<String>(
                          value: 'delete',
                          child: Row(
                            children: [
                              Icon(
                                Icons.delete_outline,
                                size: 18,
                                color: _red,
                              ),
                              SizedBox(width: 10),
                              Text('Delete', style: TextStyle(color: _red)),
                            ],
                          ),
                        ),
                      ],
                    ),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _StatusPill(status),
                  if (tracker.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEDF2FC),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.gps_fixed,
                            size: 12,
                            color: _blue,
                          ),
                          const SizedBox(width: 5),
                          Text.raw(
                            tracker,
                            style: const TextStyle(
                              color: _blue,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              const Divider(height: 1, color: _border),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: _MiniFact(
                      label: 'BREED',
                      value: breed.isEmpty ? '—' : breed,
                      raw: true,
                    ),
                  ),
                  Expanded(
                    child: _MiniFact(
                      label: 'SEX',
                      value: female ? 'Female' : 'Male',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _MiniFact(
                      label: 'AGE',
                      value: _ageText(animal['birth_date']),
                      raw: true,
                    ),
                  ),
                  Expanded(
                    child: _MiniFact(
                      label: 'WEIGHT',
                      value: _weightText(animal['weight_kg']),
                      raw: true,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniFact extends StatelessWidget {
  final String label;
  final String value;

  /// When true the value is shown as is (already translated or a raw value).
  final bool raw;

  const _MiniFact({
    required this.label,
    required this.value,
    this.raw = false,
  });

  @override
  Widget build(BuildContext context) {
    const valueStyle = TextStyle(
      color: _navy,
      fontSize: 12.5,
      fontWeight: FontWeight.w700,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            color: _muted,
            fontSize: 9,
            fontWeight: FontWeight.bold,
            letterSpacing: 0.7,
          ),
        ),
        const SizedBox(height: 4),
        raw
            ? Text.raw(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: valueStyle,
              )
            : Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: valueStyle,
              ),
      ],
    );
  }
}

// ============================================================
// DETAIL SHEET
// ============================================================

Future<void> showAnimalDetailsFromMap(
  BuildContext context,
  Map<String, dynamic> animal,
) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.white,
    constraints: const BoxConstraints(maxWidth: 620),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(20),
      ),
    ),
    builder: (sheetContext) => _AnimalDetailSheet(
      animal: animal,
      canEdit: false,
      onEdit: () {},
      onDelete: () {},
    ),
  );
}

class _AnimalDetailSheet extends StatelessWidget {
  final Map<String, dynamic> animal;
  final bool canEdit;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const _AnimalDetailSheet({
    required this.animal,
    required this.canEdit,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final species = _speciesOf(animal['species']?.toString());
    final status = _statusOf(animal['status']?.toString());
    final breed = (animal['breed'] ?? '').toString();
    final tracker = (animal['tracker_id'] ?? '').toString();
    final notes = (animal['notes'] ?? '').toString();
    final birth = animal['birth_date'];

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 14, 24, 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: _border,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              _SpeciesAvatar(species, size: 64),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text.raw(
                      '${animal['name'] ?? ''}',
                      style: const TextStyle(
                        color: _navy,
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.4,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text.raw(
                      '${species.emoji}  ${tr(species.label)}  •  '
                      '${animal['tag_number'] ?? ''}',
                      style: const TextStyle(color: _muted, fontSize: 12.5),
                    ),
                    const SizedBox(height: 10),
                    _StatusPill(status),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 22),
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: const Color(0xFFF5F7FB),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: _border),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _MiniFact(
                        label: 'BREED',
                        value: breed.isEmpty ? '—' : breed,
                        raw: true,
                      ),
                    ),
                    Expanded(
                      child: _MiniFact(
                        label: 'SEX',
                        value: animal['sex'] == 'F' ? 'Female' : 'Male',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: _MiniFact(
                        label: 'AGE',
                        value: _ageText(birth),
                        raw: true,
                      ),
                    ),
                    Expanded(
                      child: _MiniFact(
                        label: 'WEIGHT',
                        value: _weightText(animal['weight_kg']),
                        raw: true,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: _MiniFact(
                        label: 'BIRTH DATE',
                        value: birth == null ? '—' : birth.toString(),
                        raw: true,
                      ),
                    ),
                    Expanded(
                      child: _MiniFact(
                        label: 'GPS TRACKER',
                        value: tracker.isEmpty ? 'Not linked' : tracker,
                        raw: tracker.isNotEmpty,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          const Text(
            'NOTES',
            style: TextStyle(
              color: _muted,
              fontSize: 10,
              fontWeight: FontWeight.bold,
              letterSpacing: 0.8,
            ),
          ),
          const SizedBox(height: 8),
          notes.isEmpty
              ? const Text(
                  'No notes.',
                  style: TextStyle(color: _muted, fontSize: 13),
                )
              : Text.raw(
                  notes,
                  style: const TextStyle(
                    color: _navy,
                    fontSize: 13,
                    height: 1.5,
                  ),
                ),
          if (canEdit) ...[
            const SizedBox(height: 26),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: onDelete,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _red,
                      side: const BorderSide(color: _red),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    icon: const Icon(Icons.delete_outline, size: 18),
                    label: const Text('Delete'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: onEdit,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _blue,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: const Text('Edit'),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

// ============================================================
// ADD / EDIT FORM
// ============================================================

class _AnimalFormSheet extends StatefulWidget {
  final ApiService apiService;
  final Map<String, dynamic>? animal;

  const _AnimalFormSheet({
    required this.apiService,
    this.animal,
  });

  @override
  State<_AnimalFormSheet> createState() => _AnimalFormSheetState();
}

class _AnimalFormSheetState extends State<_AnimalFormSheet> {
  late final TextEditingController nameController;
  late final TextEditingController tagController;
  late final TextEditingController breedController;
  late final TextEditingController weightController;
  late final TextEditingController trackerController;
  late final TextEditingController notesController;

  late String species;
  late String sex;
  late String status;
  DateTime? birthDate;

  bool saving = false;
  String? nameError;
  String? tagError;
  String? trackerError;
  String? weightError;
  String? formError;

  bool get isEditing => widget.animal != null;

  @override
  void initState() {
    super.initState();

    final a = widget.animal;

    nameController = TextEditingController(text: a?['name']?.toString() ?? '');
    tagController =
        TextEditingController(text: a?['tag_number']?.toString() ?? '');
    breedController =
        TextEditingController(text: a?['breed']?.toString() ?? '');
    trackerController =
        TextEditingController(text: a?['tracker_id']?.toString() ?? '');
    notesController =
        TextEditingController(text: a?['notes']?.toString() ?? '');

    final weight = a?['weight_kg'];
    weightController = TextEditingController(
      text: weight is num
          ? (weight == weight.roundToDouble()
              ? weight.toStringAsFixed(0)
              : weight.toString())
          : '',
    );

    species = a?['species']?.toString() ?? 'COW';
    sex = a?['sex']?.toString() ?? 'F';
    status = a?['status']?.toString() ?? 'HEALTHY';
    birthDate = a?['birth_date'] == null
        ? null
        : DateTime.tryParse(a!['birth_date'].toString());
  }

  @override
  void dispose() {
    nameController.dispose();
    tagController.dispose();
    breedController.dispose();
    weightController.dispose();
    trackerController.dispose();
    notesController.dispose();
    super.dispose();
  }

  Future<void> pickDate() async {
    final now = DateTime.now();

    final picked = await showDatePicker(
      context: context,
      initialDate: birthDate ?? now,
      firstDate: DateTime(1990),
      lastDate: now,
    );

    if (picked != null) {
      setState(() => birthDate = picked);
    }
  }

  Future<void> save() async {
    final name = nameController.text.trim();
    final tag = tagController.text.trim();
    final tracker = trackerController.text.trim();
    final weightText = weightController.text.trim().replaceAll(',', '.');
    final weight = weightText.isEmpty ? null : double.tryParse(weightText);

    setState(() {
      nameError = name.isEmpty ? 'Please enter a name.' : null;
      tagError = tag.isEmpty ? 'Please enter a tag number.' : null;
      trackerError = tracker.isEmpty
         ? 'Please enter a GPS tracker ID.'
         : null;
      weightError = (weightText.isNotEmpty && (weight == null || weight <= 0))
          ? 'Enter a valid weight.'
          : null;
      formError = null;
    });

    if (nameError != null ||
    tagError != null ||
    weightError != null ||
    trackerError != null) {
    return;
}

    setState(() => saving = true);

    final payload = <String, dynamic>{
      'name': name,
      'tag_number': tag,
      'species': species,
      'breed': breedController.text.trim(),
      'sex': sex,
      'birth_date': birthDate == null ? null : _formatDate(birthDate!),
      'weight_kg': weight,
      'status': status,
      'tracker_id': tracker,
      'notes': notesController.text.trim(),
    };

    try {
      if (isEditing) {
        await widget.apiService.put(
          '/api/animals/${widget.animal!['id']}/',
          payload,
        );
      } else {
        await widget.apiService.post('/api/animals/', payload);
      }

      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;

      setState(() {
        saving = false;
        formError = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  InputDecoration _decoration(
    String label, {
    IconData? icon,
    String? errorText,
    String? hint,
  }) {
    return InputDecoration(
      labelText: tr(label),
      hintText: hint == null ? null : tr(hint),
      errorText: errorText == null ? null : tr(errorText),
      prefixIcon: icon == null ? null : Icon(icon, size: 20, color: _muted),
      filled: true,
      fillColor: const Color(0xFFF5F7FB),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _blue, width: 1.4),
      ),
    );
  }

  Widget _label(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8, top: 4),
      child: Text(
        text,
        style: const TextStyle(
          color: _muted,
          fontSize: 10,
          fontWeight: FontWeight.bold,
          letterSpacing: 0.8,
        ),
      ),
    );
  }

  Widget _choice({
    required bool selected,
    required Color color,
    required VoidCallback onTap,
    required Widget child,
  }) {
    return ChoiceChip(
      selected: selected,
      showCheckmark: false,
      onSelected: saving ? null : (_) => onTap(),
      backgroundColor: Colors.white,
      selectedColor: color.withValues(alpha: 0.12),
      side: BorderSide(color: selected ? color : _border),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      label: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 14, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: _border,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: const Color(0xFFEDF2FC),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(
                    isEditing ? Icons.edit_outlined : Icons.add,
                    color: _blue,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    isEditing ? 'Edit animal' : 'Add animal',
                    style: const TextStyle(
                      color: _navy,
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: saving ? null : () => Navigator.pop(context),
                  icon: const Icon(Icons.close, color: _muted),
                ),
              ],
            ),
            const SizedBox(height: 18),
            _label('SPECIES'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final s in _speciesList)
                  _choice(
                    selected: species == s.code,
                    color: s.color,
                    onTap: () => setState(() => species = s.code),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text.raw(s.emoji, style: const TextStyle(fontSize: 14)),
                        const SizedBox(width: 6),
                        Text(
                          s.label,
                          style: TextStyle(
                            color: species == s.code ? s.color : _navy,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            TextField(
              controller: nameController,
              textCapitalization: TextCapitalization.words,
              decoration: _decoration(
                'Name',
                icon: Icons.pets_outlined,
                errorText: nameError,
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: tagController,
              decoration: _decoration(
                'Tag number',
                icon: Icons.sell_outlined,
                errorText: tagError,
                hint: 'e.g. TN-0142',
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: breedController,
              textCapitalization: TextCapitalization.words,
              decoration: _decoration(
                'Breed',
                icon: Icons.category_outlined,
              ),
            ),
            const SizedBox(height: 16),
            _label('SEX'),
            Wrap(
              spacing: 8,
              children: [
                _choice(
                  selected: sex == 'F',
                  color: _blue,
                  onTap: () => setState(() => sex = 'F'),
                  child: Text(
                    'Female',
                    style: TextStyle(
                      color: sex == 'F' ? _blue : _navy,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                _choice(
                  selected: sex == 'M',
                  color: _blue,
                  onTap: () => setState(() => sex = 'M'),
                  child: Text(
                    'Male',
                    style: TextStyle(
                      color: sex == 'M' ? _blue : _navy,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: saving ? null : pickDate,
                    child: InputDecorator(
                      decoration: _decoration(
                        'Birth date',
                        icon: Icons.cake_outlined,
                      ),
                      child: birthDate == null
                          ? const Text(
                              'Select a date',
                              style: TextStyle(color: _muted, fontSize: 14),
                            )
                          : Text.raw(
                              _formatDate(birthDate!),
                              style: const TextStyle(
                                color: _navy,
                                fontSize: 14,
                              ),
                            ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: weightController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: _decoration(
                      'Weight (kg)',
                      icon: Icons.monitor_weight_outlined,
                      errorText: weightError,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            _label('HEALTH STATUS'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final s in _statusList)
                  _choice(
                    selected: status == s.code,
                    color: s.color,
                    onTap: () => setState(() => status = s.code),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(s.icon, size: 14, color: s.color),
                        const SizedBox(width: 6),
                        Text(
                          s.label,
                          style: TextStyle(
                            color: status == s.code ? s.color : _navy,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            TextField(
               controller: trackerController,
               textCapitalization: TextCapitalization.characters,
               decoration: _decoration(
               'GPS tracker ID *',
               icon: Icons.gps_fixed,
               hint: 'e.g. T004',
               errorText: trackerError,
             ),
            onChanged: (_) {
               if (trackerError != null) {
               setState(() => trackerError = null);
              }
            },
   ),
            const SizedBox(height: 14),
            TextField(
              controller: notesController,
              minLines: 2,
              maxLines: 4,
              textCapitalization: TextCapitalization.sentences,
              decoration: _decoration(
                'Notes (optional)',
                icon: Icons.notes,
              ),
            ),
            if (formError != null) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF0F0),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.error_outline, color: _red, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        formError!,
                        style: const TextStyle(color: _red, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 22),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: saving ? null : () => Navigator.pop(context),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _navy,
                      side: const BorderSide(color: _border),
                      padding: const EdgeInsets.symmetric(vertical: 15),
                    ),
                    child: const Text('Cancel'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: ElevatedButton(
                    onPressed: saving ? null : save,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _blue,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 15),
                    ),
                    child: saving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Text(isEditing ? 'Save changes' : 'Add animal'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
