// F89 FR-8:账户远端数据源「参数 → 请求」的往返。数据源自建 gRPC 客户端、没有
// 可注入的缝,直接核对 buildUpdateRequest 的产物;两层断言:逐字段对传入值、
// 全字段置位。
import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grpc/grpc.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/account/data/account_remote_ds.dart';
import 'package:yucai_client/account/data/mappers/account_mapper.dart';
import 'package:yucai_client/account/domain/repositories/account_repository.dart';
import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/core/network/auth_interceptor.dart';
import 'package:yucai_client/core/network/auth_retry.dart';
import 'package:yucai_client/core/network/grpc_client.dart';
import 'package:yucai_client/proto/account/v1/account.pb.dart' as pb;

import '../../support/proto_fields_set.dart';

class _MockGrpcClient extends Mock implements GrpcClient {}

/// 每个参数都给非默认值且互不相同(时间都用 UTC,断言比时刻)。
UpdateAccountParams fullParams() => UpdateAccountParams(
      id: 'a-1',
      version: 4,
      name: '工资卡',
      icon: 'bank',
      color: '#112233',
      parentId: 'cat-9',
      institution: '招商银行',
      cardNumberTail: '6789',
      notes: '发薪用',
      goldProductType: 'AU9999',
      creditLimitCents: 500000,
      status: AccountStatus.archived,
      // 这两个是本机专用参数(proto 里没有对应字段),远端不发。
      isSystem: true,
      clearCreditScheduleDays: true,
      openingDate: DateTime.utc(2020, 1, 2),
      interestRate: 1.5,
      creditBillingDay: 5,
      creditRepaymentDay: 25,
      creditAnnualFeeCents: 60000,
      investCostCents: 70000,
      investMarketValueCents: 80000,
      investReturnYtd: 2.5,
      fixedPrincipalCents: 90000,
      fixedStartDate: DateTime.utc(2021, 2, 3),
      fixedMaturityDate: DateTime.utc(2024, 2, 3),
      fixedTermMonths: 36,
      goldQuantity: 3.5,
      goldBuyPriceCents: 100000,
      goldCurrentPriceCents: 110000,
      estatePurchasePriceCents: 120000,
      estateCurrentValueCents: 130000,
      estatePurchaseDate: DateTime.utc(2022, 3, 4),
      estateDepreciationRate: 4.5,
      loanOriginalCents: 140000,
      loanRemainingCents: 135000,
      loanMonthlyCents: 15000,
      loanNextPaymentDate: DateTime.utc(2026, 2, 5),
      currentBalanceCents: 160000,
    );

void main() {
  late _MockGrpcClient grpcClient;
  late AccountRemoteDataSource ds;

  setUp(() {
    grpcClient = _MockGrpcClient();
    // 构造体里自建 gRPC 客户端,读 GrpcClient 的 channel 与 authInterceptor:各打一个桩。
    when(() => grpcClient.channel)
        .thenReturn(ClientChannel('localhost', port: 9999));
    when(() => grpcClient.authInterceptor).thenReturn(AuthInterceptor());
    ds = AccountRemoteDataSource(
        grpcClient, AuthRetryCaller(), const AccountMapper());
  });

  test('update 的每个参数都进了请求(F89 FR-8)', () {
    final p = fullParams();
    final req = ds.buildUpdateRequest(p);

    expect(req.id, 'a-1');
    expect(req.version, Int64(4));
    expect(req.name, '工资卡');
    expect(req.icon, 'bank');
    expect(req.color, '#112233');
    expect(req.institution, '招商银行');
    expect(req.creditLimitCents, Int64(500000));
    expect(req.parentId, 'cat-9');
    expect(req.status, pb.AccountStatus.ACCOUNT_STATUS_ARCHIVED);
    expect(req.cardNumberTail, '6789');
    expect(req.notes, '发薪用');
    expect(req.openingDate.toDateTime(), p.openingDate);
    expect(req.interestRate, 1.5);
    expect(req.creditBillingDay, 5);
    expect(req.creditRepaymentDay, 25);
    expect(req.creditAnnualFeeCents, Int64(60000));
    expect(req.investCostCents, Int64(70000));
    expect(req.investMarketValueCents, Int64(80000));
    expect(req.investReturnYtd, 2.5);
    expect(req.fixedPrincipalCents, Int64(90000));
    expect(req.fixedStartDate.toDateTime(), p.fixedStartDate);
    expect(req.fixedMaturityDate.toDateTime(), p.fixedMaturityDate);
    expect(req.fixedTermMonths, 36);
    expect(req.goldProductType, 'AU9999');
    expect(req.goldQuantity, 3.5);
    expect(req.goldBuyPriceCents, Int64(100000));
    expect(req.goldCurrentPriceCents, Int64(110000));
    expect(req.estatePurchasePriceCents, Int64(120000));
    expect(req.estateCurrentValueCents, Int64(130000));
    expect(req.estatePurchaseDate.toDateTime(), p.estatePurchaseDate);
    expect(req.estateDepreciationRate, 4.5);
    expect(req.loanOriginalCents, Int64(140000));
    expect(req.loanRemainingCents, Int64(135000));
    expect(req.loanMonthlyCents, Int64(15000));
    expect(req.loanNextPaymentDate.toDateTime(), p.loanNextPaymentDate);
    expect(req.currentBalanceCents, Int64(160000));
    // 接口里有、参数里没有的只有 chart_code:UpdateAccountParams 没有这个参数,
    // 客户端没有改科目编码的入口,有意不发。其余 36 个请求字段都置了位。
    expectAllFieldsSet(req, exempt: {
      'chartCode': 'UpdateAccountParams 没有这个参数:客户端没有改科目编码的入口,有意不发',
    });
  });
}
