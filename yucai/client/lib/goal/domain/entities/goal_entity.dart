import 'package:equatable/equatable.dart';

/// 目标类型(对齐 proto GoalType,但去 UNSPECIFIED 占位:业务值从 0 起)。
///
/// proto GoalType 有 GOAL_TYPE_UNSPECIFIED=0 占位,业务值从 1 起;domain 枚举
/// 无占位,业务值从 0 起。mapper 显式按 NAME 映射(参照 holding mapper 模式),
/// 绝不按 int 强转 —— 否则会 off-by-one。
enum GoalType { savings, debtPayoff, investment }

/// 目标视图(对齐 proto GoalDTO)。
///
/// 与 budget BudgetView 同款:Equatable + 派生 getter(progressPct /
/// remainingCents),纯计算无 IO。linkedAccountIds / linkedDebtIds 为 proto
/// repeated string(field 17 / 18,多账户关联)。
///
/// notes 空串 → null(mapper 处理,proto unset scalar string 默认 '' 但 UI 层
/// 需区分 "无备注" 省略 chip)。
class GoalView extends Equatable {
  const GoalView({
    required this.id,
    required this.name,
    required this.type,
    required this.targetAmountCents,
    this.currentAmountCents = 0,
    this.currencyCode = 'CNY',
    this.deadline,
    this.linkedAccountIds = const [],
    this.linkedDebtIds = const [],
    this.notes,
    this.isCompleted = false,
    this.version = 0, // F89:乐观锁版本号;0 = 未知(没接上版本号的来源)
  });

  final String id;
  final String name;
  final GoalType type; // savings / debtPayoff / investment
  final int targetAmountCents; // 目标金额(分)
  final int currentAmountCents; // 当前已存/已还金额(分,server actuals 计算)
  final String currencyCode; // ISO 4217
  final DateTime? deadline; // 目标截止日(proto Timestamp → DateTime?)
  final List<String> linkedAccountIds; // 关联账户 id 列表(proto repeated string)
  final List<String> linkedDebtIds; // 关联债务 id 列表(proto repeated string)
  final String? notes; // 备注(proto 空串 → null)
  final bool isCompleted; // 是否已完成

  /// F89:乐观锁版本号(服务端 GoalDTO.version / 本机行的 version);
  /// 0 = 未知。编辑提交原样带回,服务端与本机库都按它做乐观锁。
  final int version;

  /// 完成率 %(currentAmount / targetAmount * 100)。targetAmount 为 0 时返回 0
  /// 避免 NaN / Infinity。
  double get progressPct =>
      targetAmountCents == 0 ? 0 : currentAmountCents / targetAmountCents * 100;

  /// 剩余金额(分,targetAmount - currentAmount)。
  int get remainingCents => targetAmountCents - currentAmountCents;

  @override
  List<Object?> get props => [
        id,
        name,
        type,
        targetAmountCents,
        currentAmountCents,
        currencyCode,
        deadline,
        linkedAccountIds,
        linkedDebtIds,
        notes,
        isCompleted,
        version,
      ];
}

/// 目标进度历史点(对齐 proto ProgressPoint)。
///
/// 一条 = 一个日期的目标当前金额快照(server scheduler 每日计算 actuals 后落
/// 库)。Task 3 趋势曲线消费:横轴 date,纵轴 currentAmountCents。
///
/// Mapper:proto Timestamp → DateTime,proto Int64 → int(参照 goalDtoToView
/// 的 currentAmountCents 转换)。date 必填(server 总会写时间戳);currentAmountCents
/// 默认 0(proto unset Int64 → 0)。
class GoalProgressPoint extends Equatable {
  const GoalProgressPoint({
    required this.date,
    required this.currentAmountCents,
  });

  final DateTime date; // 快照日期(proto Timestamp → DateTime)
  final int currentAmountCents; // 当日当前金额(分,Int64 → int)

  @override
  List<Object?> get props => [date, currentAmountCents];
}
