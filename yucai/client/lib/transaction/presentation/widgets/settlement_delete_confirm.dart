import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import 'package:yucai_client/core/theme/app_design.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_removal_listener.dart';

/// F77(7/10) 登录在线(远端权威)下暂不支持撤销提前结清 —— 与仓库
/// `TransactionRepository.delete` 在线分支的拒绝文案同串;两处删除钮
/// 禁用时用它写明原因。
const String kSettlementDeleteOnlineNote = '登录在线模式下暂不支持撤销提前结清';

/// F77(7/10) GetIt 里查结清关联端口;没注册(测试环境)返回空,不抛。
SettlementTransactionLookup? settlementLookupOrNull() =>
    GetIt.instance.isRegistered<SettlementTransactionLookup>()
        ? GetIt.instance<SettlementTransactionLookup>()
        : null;

/// F77(7/10) 共用删除确认框(交易详情页悬浮簇/快捷项、交易列表页与账户
/// 详情页「近期交易」的行右键「删除」):[link] 为空 = 普通交易,标题、
/// 正文、按钮与旧确认框逐字相同;非空 = 结清交易,换成结清专用文案(删了
/// 会撤销结清,用户要先知道)。返回真 = 用户确认删除。
Future<bool> confirmDeleteTransaction(
  BuildContext context, {
  required String description,
  SettlementLink? link,
}) {
  final title = link == null ? '删除交易' : '删除结清交易';
  final String body;
  if (link == null) {
    body = '删除「${description.isEmpty ? '此交易' : description}」'
        '将生成一条冲销分录，撤销该笔借贷记录。此操作不可撤销。';
  } else if (link.isReceivable) {
    body = '这是「${link.debtName}」的结清交易。删除后,'
        '${link.settledPeriodCount} 期会退回未收,'
        '收款账户和借出款账户的余额回到结清之前。';
  } else {
    body = '这是「${link.debtName}」的结清交易。删除后,'
        '${link.settledPeriodCount} 期会退回未还,'
        '还款账户和贷款账户的余额回到结清之前。';
  }
  return showDialog<bool>(
    context: context,
    builder: (dctx) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(dctx, false),
            child: const Text('取消')),
        TextButton(
          onPressed: () => Navigator.pop(dctx, true),
          child: Text(link == null ? '删除' : '删除并撤销结清',
              style: TextStyle(color: context.yucai.negative)),
        ),
      ],
    ),
  ).then((ok) => ok == true);
}
