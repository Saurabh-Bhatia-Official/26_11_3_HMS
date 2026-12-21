import 'dart:convert';

/// Bed record model representing hospital beds and occupancy status.
class BedModel {
  factory BedModel.fromMap(Map<String, dynamic> map) {
    return BedModel(
      id: map['id'] as int? ?? 0,
      bedNo: map['bed_no'] as String? ?? '',
      ward: map['ward'] as String? ?? '',
      type: (map['bed_type'] ?? map['type']) as String? ?? 'general',
      tariffPaise:
          (map['tariff_paise'] ?? map['daily_tariff_paise']) as int? ?? 0,
      status: map['status'] as String? ?? 'available',
      patientName: map['patient_name'] as String?,
      uhid: map['uhid'] as String?,
      roomId: (map['room_id'] as num?)?.toInt() ?? 0,
      wardId: (map['ward_id'] as num?)?.toInt() ?? 0,
      roomNo: map['room_no'] as String? ?? '',
      floor: (map['floor'] as num?)?.toInt() ??
          int.tryParse(map['floor']?.toString() ?? '') ??
          0,
      createdAt: map['created_at'] as String? ?? '',
      updatedAt: map['updated_at'] as String? ?? '',
      serverId: (map['server_id'] as num?)?.toInt(),
    );
  }

  factory BedModel.fromJson(String source) =>
      BedModel.fromMap(jsonDecode(source) as Map<String, dynamic>);
  const BedModel({
    required this.id,
    required this.bedNo,
    required this.ward,
    required this.type,
    required this.tariffPaise,
    required this.status,
    this.patientName,
    this.uhid,
    this.roomId = 0,
    this.wardId = 0,
    this.roomNo = '',
    this.floor = 0,
    this.createdAt = '',
    this.updatedAt = '',
    this.serverId,
  });

  String get tariffFormatted => tariffPaise > 0
      ? '₹${(tariffPaise / 100).toStringAsFixed(0)}/day'
      : 'Free';

  bool get isAvailable => status.toLowerCase() == 'available';
  bool get isOccupied => status.toLowerCase() == 'occupied';
  bool get isCleaning => status.toLowerCase() == 'cleaning';
  bool get isMaintenance => status.toLowerCase() == 'maintenance';
  final int id;
  final String bedNo;
  final String ward;
  final String type;
  final int tariffPaise;
  final String status;
  final String? patientName;
  final String? uhid;
  final int roomId;
  final int wardId;
  final String roomNo;
  final int floor;
  final String createdAt;
  final String updatedAt;
  final int? serverId;

  int get effectiveServerId => serverId ?? id;

  Map<String, dynamic> toMap() => {
        if (id > 0) 'id': id,
        if (serverId != null) 'server_id': serverId,
        'bed_no': bedNo,
        'ward': ward,
        'bed_type': type,
        'tariff_paise': tariffPaise,
        'status': status,
        'patient_name': patientName,
        'uhid': uhid,
        'room_id': roomId,
        'ward_id': wardId,
        'room_no': roomNo,
        'floor': floor,
        'created_at': createdAt,
        'updated_at': updatedAt,
      };

  String toJson() => jsonEncode(toMap());

  BedModel copyWith({
    int? id,
    String? bedNo,
    String? ward,
    String? type,
    int? tariffPaise,
    String? status,
    String? patientName,
    String? uhid,
    int? roomId,
    int? wardId,
    String? roomNo,
    int? floor,
    String? createdAt,
    String? updatedAt,
    int? serverId,
    bool clearPatient = false,
  }) {
    return BedModel(
      id: id ?? this.id,
      bedNo: bedNo ?? this.bedNo,
      ward: ward ?? this.ward,
      type: type ?? this.type,
      tariffPaise: tariffPaise ?? this.tariffPaise,
      status: status ?? this.status,
      patientName: clearPatient ? null : (patientName ?? this.patientName),
      uhid: clearPatient ? null : (uhid ?? this.uhid),
      roomId: roomId ?? this.roomId,
      wardId: wardId ?? this.wardId,
      roomNo: roomNo ?? this.roomNo,
      floor: floor ?? this.floor,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      serverId: serverId ?? this.serverId,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BedModel &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          bedNo == other.bedNo &&
          ward == other.ward;

  @override
  int get hashCode => id.hashCode ^ bedNo.hashCode ^ ward.hashCode;

  @override
  String toString() => 'BedModel(bedNo: $bedNo, ward: $ward, status: $status)';
}

/// Hospital Ward model
class WardModel {
  const WardModel({
    required this.id,
    required this.uuid,
    required this.name,
    this.wardCode = '',
    this.description = '',
    this.isActive = true,
    this.totalBeds = 0,
    this.occupiedBeds = 0,
    this.createdAt = '',
    this.updatedAt = '',
    this.serverId,
    this.syncStatus = 'synced',
  });

  factory WardModel.fromMap(Map<String, dynamic> map) {
    return WardModel(
      id: (map['id'] as num?)?.toInt() ?? 0,
      uuid: map['uuid'] as String? ?? '',
      name: map['name'] as String? ?? '',
      wardCode: (map['wardCode'] ?? map['ward_code']) as String? ?? '',
      description: map['description'] as String? ?? '',
      isActive: map['active'] is bool
          ? map['active'] as bool
          : (map['is_active'] is int)
              ? (map['is_active'] as int) == 1
              : (map['is_active'] as bool? ?? true),
      totalBeds: (map['total_beds'] as num?)?.toInt() ?? 0,
      occupiedBeds: (map['occupied_beds'] as num?)?.toInt() ?? 0,
      createdAt: (map['createdAt'] ?? map['created_at']) as String? ?? '',
      updatedAt: (map['updatedAt'] ?? map['updated_at']) as String? ?? '',
      serverId: (map['server_id'] as num?)?.toInt(),
      syncStatus: map['sync_status'] as String? ?? 'synced',
    );
  }

  factory WardModel.fromJson(String source) =>
      WardModel.fromMap(jsonDecode(source) as Map<String, dynamic>);
  final int id;
  final String uuid;
  final String name;
  final String wardCode;
  final String description;
  final bool isActive;
  final int totalBeds;
  final int occupiedBeds;
  final String createdAt;
  final String updatedAt;
  final int? serverId;
  final String syncStatus;

  int get effectiveServerId => serverId ?? id;
  bool get isPendingSync => syncStatus == 'pending';

  int get availableBeds => (totalBeds - occupiedBeds).clamp(0, totalBeds);
  double get occupancyRate =>
      totalBeds > 0 ? (occupiedBeds / totalBeds) * 100 : 0.0;

  Map<String, dynamic> toMap() => {
        if (id > 0) 'id': id,
        if (serverId != null) 'server_id': serverId,
        'uuid': uuid,
        'name': name,
        'wardCode': wardCode,
        'description': description,
        'is_active': isActive ? 1 : 0,
        'total_beds': totalBeds,
        'occupied_beds': occupiedBeds,
        'sync_status': syncStatus,
        'created_at': createdAt,
        'updated_at': updatedAt,
      };

  String toJson() => jsonEncode(toMap());

  WardModel copyWith({
    int? id,
    String? uuid,
    String? name,
    String? wardCode,
    String? description,
    bool? isActive,
    int? totalBeds,
    int? occupiedBeds,
    String? createdAt,
    String? updatedAt,
    int? serverId,
    String? syncStatus,
  }) {
    return WardModel(
      id: id ?? this.id,
      uuid: uuid ?? this.uuid,
      name: name ?? this.name,
      wardCode: wardCode ?? this.wardCode,
      description: description ?? this.description,
      isActive: isActive ?? this.isActive,
      totalBeds: totalBeds ?? this.totalBeds,
      occupiedBeds: occupiedBeds ?? this.occupiedBeds,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      serverId: serverId ?? this.serverId,
      syncStatus: syncStatus ?? this.syncStatus,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WardModel &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          name == other.name;

  @override
  int get hashCode => id.hashCode ^ name.hashCode;

  @override
  String toString() => 'WardModel(name: $name, beds: $occupiedBeds/$totalBeds)';
}

/// Room within a ward.
///
/// Field names align with the Spring Boot Room API. [fromMap] also accepts
/// legacy SQLite snake_case keys so existing local data remains readable.
class RoomModel {
  const RoomModel({
    required this.id,
    required this.uuid,
    required this.wardId,
    String? roomNumber,
    String? roomNo,
    this.wardName = '',
    this.roomType = '',
    this.floor = '',
    this.description = '',
    bool? active,
    bool? isActive,
    this.createdAt = '',
    this.updatedAt = '',
    this.serverId,
    this.serverWardId,
    this.syncStatus = 'synced',
  })  : roomNumber = roomNumber ?? roomNo ?? '',
        active = active ?? isActive ?? true;

  factory RoomModel.fromMap(Map<String, dynamic> map) {
    final rawFloor = map['floor'];
    return RoomModel(
      id: (map['id'] as num?)?.toInt() ?? 0,
      uuid: map['uuid'] as String? ?? '',
      wardId: _readInt(map['wardId'] ?? map['ward_id']),
      wardName: map['wardName'] as String? ?? map['ward_name'] as String? ?? '',
      roomNumber:
          map['roomNumber'] as String? ?? map['room_no'] as String? ?? '',
      roomType: map['roomType'] as String? ?? map['room_type'] as String? ?? '',
      floor: rawFloor?.toString() ?? '',
      description: map['description'] as String? ?? '',
      active: _readBool(
        map['active'] ?? map['is_active'],
        defaultValue: true,
      ),
      createdAt:
          map['createdAt'] as String? ?? map['created_at'] as String? ?? '',
      updatedAt:
          map['updatedAt'] as String? ?? map['updated_at'] as String? ?? '',
      serverId: (map['server_id'] as num?)?.toInt(),
      serverWardId: (map['server_ward_id'] as num?)?.toInt(),
      syncStatus: map['sync_status'] as String? ?? 'synced',
    );
  }
  final int id;
  final String uuid;
  final int wardId;
  final String wardName;
  final String roomNumber;
  final String roomType;
  final String floor;
  final String description;
  final bool active;
  final String createdAt;
  final String updatedAt;
  final int? serverId;
  final int? serverWardId;
  final String syncStatus;

  int get effectiveServerId => serverId ?? id;
  int get effectiveServerWardId => serverWardId ?? wardId;
  bool get isPendingSync => syncStatus == 'pending';

  /// Backward-compatible alias for older UI code.
  @Deprecated('Use roomNumber instead.')
  String get roomNo => roomNumber;

  /// Backward-compatible alias for older UI code.
  @Deprecated('Use active instead.')
  bool get isActive => active;

  static int _readInt(dynamic value, {int defaultValue = 0}) {
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value) ?? defaultValue;
    return defaultValue;
  }

  static bool _readBool(dynamic value, {bool defaultValue = true}) {
    if (value is bool) return value;
    if (value is num) return value != 0;
    if (value is String) {
      final normalized = value.toLowerCase().trim();
      if (normalized == 'true' || normalized == '1') return true;
      if (normalized == 'false' || normalized == '0') return false;
    }
    return defaultValue;
  }

  /// Serializes using backend JSON property names (camelCase).
  Map<String, dynamic> toApiMap() => {
        if (id > 0) 'id': id,
        'uuid': uuid,
        'wardId': wardId,
        'roomNumber': roomNumber,
        'roomType': roomType,
        'floor': floor,
        'description': description,
        'active': active,
        'createdAt': createdAt,
        'updatedAt': updatedAt,
      };

  /// Serializes only the fields accepted by the Spring Boot create/update DTO.
  Map<String, dynamic> toRequestMap() => {
        'wardId': wardId,
        'roomNumber': roomNumber,
        'roomType': roomType,
        'floor': floor.isEmpty ? null : floor,
        'description': description.isEmpty ? null : description,
      };

  String toRequestJson() => jsonEncode(toRequestMap());

  /// Serializes using legacy SQLite-style keys for local persistence.
  /// This does not imply that a Room table currently exists in SQLite.
  Map<String, dynamic> toMap() => {
        if (id > 0) 'id': id,
        'uuid': uuid,
        'ward_id': wardId,
        'ward_name': wardName,
        'room_no': roomNumber,
        'room_type': roomType,
        'floor': floor,
        'description': description,
        'is_active': active ? 1 : 0,
        'created_at': createdAt,
        'updated_at': updatedAt,
      };

  String toJson() => jsonEncode(toApiMap());

  RoomModel copyWith({
    int? id,
    String? uuid,
    int? wardId,
    String? wardName,
    String? roomNumber,
    String? roomNo,
    String? roomType,
    String? floor,
    String? description,
    bool? active,
    bool? isActive,
    String? createdAt,
    String? updatedAt,
    int? serverId,
    int? serverWardId,
    String? syncStatus,
  }) {
    return RoomModel(
      id: id ?? this.id,
      uuid: uuid ?? this.uuid,
      wardId: wardId ?? this.wardId,
      wardName: wardName ?? this.wardName,
      roomNumber: roomNumber ?? roomNo ?? this.roomNumber,
      roomType: roomType ?? this.roomType,
      floor: floor ?? this.floor,
      description: description ?? this.description,
      active: active ?? isActive ?? this.active,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      serverId: serverId ?? this.serverId,
      serverWardId: serverWardId ?? this.serverWardId,
      syncStatus: syncStatus ?? this.syncStatus,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RoomModel &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          roomNumber == other.roomNumber;

  @override
  int get hashCode => id.hashCode ^ roomNumber.hashCode;

  @override
  String toString() => 'RoomModel(roomNumber: $roomNumber, ward: $wardName)';
}

/// Bed transfer event audit model
class BedTransferModel {
  const BedTransferModel({
    required this.id,
    required this.uuid,
    required this.admissionId,
    required this.fromBedNo,
    required this.toBedNo,
    required this.transferredAt,
    this.reason = '',
    this.transferredBy = '',
  });

  factory BedTransferModel.fromMap(Map<String, dynamic> map) {
    return BedTransferModel(
      id: map['id'] as int? ?? 0,
      uuid: map['uuid'] as String? ?? '',
      admissionId: map['admission_id'] as int? ?? 0,
      fromBedNo: map['from_bed_no'] as String? ?? '',
      toBedNo: map['to_bed_no'] as String? ?? '',
      transferredAt: map['transferred_at'] as String? ?? '',
      reason: map['reason'] as String? ?? '',
      transferredBy: map['transferred_by'] as String? ?? '',
    );
  }

  factory BedTransferModel.fromJson(String source) =>
      BedTransferModel.fromMap(jsonDecode(source) as Map<String, dynamic>);
  final int id;
  final String uuid;
  final int admissionId;
  final String fromBedNo;
  final String toBedNo;
  final String transferredAt;
  final String reason;
  final String transferredBy;

  Map<String, dynamic> toMap() => {
        if (id > 0) 'id': id,
        'uuid': uuid,
        'admission_id': admissionId,
        'from_bed_no': fromBedNo,
        'to_bed_no': toBedNo,
        'transferred_at': transferredAt,
        'reason': reason,
        'transferred_by': transferredBy,
      };

  String toJson() => jsonEncode(toMap());

  BedTransferModel copyWith({
    int? id,
    String? uuid,
    int? admissionId,
    String? fromBedNo,
    String? toBedNo,
    String? transferredAt,
    String? reason,
    String? transferredBy,
  }) {
    return BedTransferModel(
      id: id ?? this.id,
      uuid: uuid ?? this.uuid,
      admissionId: admissionId ?? this.admissionId,
      fromBedNo: fromBedNo ?? this.fromBedNo,
      toBedNo: toBedNo ?? this.toBedNo,
      transferredAt: transferredAt ?? this.transferredAt,
      reason: reason ?? this.reason,
      transferredBy: transferredBy ?? this.transferredBy,
    );
  }

  @override
  String toString() => 'BedTransfer($fromBedNo -> $toBedNo at $transferredAt)';
}
