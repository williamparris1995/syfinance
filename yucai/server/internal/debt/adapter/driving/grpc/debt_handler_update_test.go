package grpc

import (
	"context"
	"errors"
	"testing"

	"github.com/google/uuid"
	"github.com/yucai/server/internal/debt/application"
	"github.com/yucai/server/internal/debt/domain"
	pb "github.com/yucai/server/internal/proto/debt/v1"
	"github.com/yucai/server/internal/shared/testutil/protofields"
	"google.golang.org/protobuf/proto"
)

// F89 FR-1、FR-2、FR-7:债务更新处理函数。应用服务换成记录型的假实现,
// 测试停在应用层门口(期表结果由 application 包的用例钉住)。

// recordingDebtService 记下处理函数交来的应用层请求后返回一个错误,跳过响应映射。
type recordingDebtService struct {
	debtService
	got application.UpdateDebtRequest
}

func (r *recordingDebtService) UpdateDebt(_ context.Context, req application.UpdateDebtRequest) (*application.DebtDTO, error) {
	r.got = req
	return nil, errors.New("stop after capture")
}

func newRecordingDebtHandler() (*recordingDebtService, *DebtHandler) {
	rec := &recordingDebtService{}
	return rec, NewDebtHandler(rec, nil, nil)
}

// newFilledUpdateDebtRequest 全字段置位;格式有要求的字符串字段(Fill 给的不是合法 UUID 或日期)在这里覆盖。
func newFilledUpdateDebtRequest(t *testing.T) *pb.UpdateDebtRequest {
	t.Helper()
	req := &pb.UpdateDebtRequest{}
	if err := protofields.Fill(req); err != nil {
		t.Fatalf("Fill: %v", err)
	}
	req.Id = uuid.NewString()
	req.CollectionAccountId = uuid.NewString()
	req.DueDate = "2026-02-03"
	return req
}

// debtUpdateMatch:请求字段到应用层请求的对照。名称按名字转换对得上的不写;
// 债务更新的 19 个请求字段在 F89 修复后全部有去处,没有豁免项。
var debtUpdateMatch = protofields.Match{
	Alias: map[string]string{
		"id":                    "ID",
		"collection_account_id": "CollectionAccountID",
	},
}

func TestUpdateDebt_RoundTrip_AllFieldsReachApplication(t *testing.T) {
	rec, h := newRecordingDebtHandler()
	req := newFilledUpdateDebtRequest(t)
	_, _ = h.UpdateDebt(ctxWithTenant(uuid.New()), req)
	protofields.Assert(t, req, &rec.got, debtUpdateMatch)
}

func TestUpdateDebt_InterestWaiverReachesApplication(t *testing.T) {
	rec, h := newRecordingDebtHandler()
	req := &pb.UpdateDebtRequest{Id: uuid.NewString(), InterestWaivedCents: proto.Int64(2000)}
	_, _ = h.UpdateDebt(ctxWithTenant(uuid.New()), req)
	if rec.got.InterestWaivedCents == nil || *rec.got.InterestWaivedCents != 2000 {
		t.Fatalf("应用层应收到的利息减免是 2000,实际 %v", rec.got.InterestWaivedCents)
	}
}

func TestUpdateDebt_InterestWaiverClearReachesApplication(t *testing.T) {
	rec, h := newRecordingDebtHandler()
	req := &pb.UpdateDebtRequest{Id: uuid.NewString(), InterestWaivedCents: proto.Int64(0)}
	_, _ = h.UpdateDebt(ctxWithTenant(uuid.New()), req)
	if rec.got.InterestWaivedCents == nil || *rec.got.InterestWaivedCents != 0 {
		t.Fatalf("清空减免应让应用层收到指向 0 的指针,实际 %v", rec.got.InterestWaivedCents)
	}
}

func TestUpdateDebt_InterestWaiverAbsentKeepsNil(t *testing.T) {
	rec, h := newRecordingDebtHandler()
	req := &pb.UpdateDebtRequest{Id: uuid.NewString()}
	_, _ = h.UpdateDebt(ctxWithTenant(uuid.New()), req)
	if rec.got.InterestWaivedCents != nil {
		t.Fatalf("请求没带利息减免时应用层应收到 nil(保持现状),实际 %v", *rec.got.InterestWaivedCents)
	}
}

func TestUpdateDebt_InterestFirstAmortizationIsRecognized(t *testing.T) {
	rec, h := newRecordingDebtHandler()
	req := &pb.UpdateDebtRequest{Id: uuid.NewString(), AmortizationMethod: pb.AmortizationMethod_AMORTIZATION_INTEREST_FIRST}
	_, _ = h.UpdateDebt(ctxWithTenant(uuid.New()), req)
	if rec.got.AmortizationMethod != domain.AmortizationInterestFirst {
		t.Fatalf("应用层应收到的摊还方法是「先息后本」(%d),实际 %d", domain.AmortizationInterestFirst, rec.got.AmortizationMethod)
	}
}

func TestUpdateDebt_UnspecifiedAmortizationKeepsCurrent(t *testing.T) {
	rec, h := newRecordingDebtHandler()
	req := &pb.UpdateDebtRequest{Id: uuid.NewString(), AmortizationMethod: pb.AmortizationMethod_AMORTIZATION_UNSPECIFIED}
	_, _ = h.UpdateDebt(ctxWithTenant(uuid.New()), req)
	if rec.got.AmortizationMethod != 0 {
		t.Fatalf("请求没选摊还方法时应用层应收到「保持现状」(0),实际 %d", rec.got.AmortizationMethod)
	}
}
