package grpc

import (
	"context"
	"errors"
	"testing"

	"github.com/google/uuid"
	authgrpc "github.com/yucai/server/internal/auth/adapter/driving/grpc"
	"github.com/yucai/server/internal/budget/application"
	pb "github.com/yucai/server/internal/proto/budget/v1"
	"github.com/yucai/server/internal/shared/testutil/protofields"
)

// F89 FR-7:预算更新处理函数。应用服务换成记录型的假实现,测试停在应用层门口。

// recordingBudgetService 记下处理函数交来的应用层请求后返回一个错误,跳过响应映射。
type recordingBudgetService struct {
	budgetService
	got application.UpdateBudgetRequest
}

func (r *recordingBudgetService) UpdateBudget(_ context.Context, req application.UpdateBudgetRequest) (*application.BudgetDTO, error) {
	r.got = req
	return nil, errors.New("stop after capture")
}

func newRecordingBudgetHandler() (*recordingBudgetService, *BudgetHandler) {
	rec := &recordingBudgetService{}
	return rec, NewBudgetHandler(rec)
}

func ctxWithTenant(tenantID uuid.UUID) context.Context {
	ctx := authgrpc.WithTenantID(context.Background(), tenantID)
	return authgrpc.WithUserID(ctx, uuid.New())
}

// newFilledUpdateBudgetRequest 全字段置位;要是合法 UUID 的字符串字段(Fill 给的不是)在 Fill 之后覆盖。
// 条目放两条:一条元素看不出顺序被换。
func newFilledUpdateBudgetRequest(t *testing.T) *pb.UpdateBudgetRequest {
	t.Helper()
	req := &pb.UpdateBudgetRequest{}
	if err := protofields.Fill(req); err != nil {
		t.Fatalf("Fill: %v", err)
	}
	req.Id = uuid.NewString()
	req.Items[0].AccountId = uuid.NewString()
	req.Items = append(req.Items, &pb.BudgetItemInput{
		AccountId:          uuid.NewString(),
		PlannedAmountCents: 777,
		Notes:              "第二条",
	})
	return req
}

// budgetUpdateMatch:请求字段到应用层请求的对照。4 个请求字段(含条目里的 3 个)全部有去处,没有豁免项;
// 名称按名字转换对不上的是 ID 结尾的两个。
var budgetUpdateMatch = protofields.Match{
	Alias: map[string]string{
		"id":               "BudgetID",
		"items.account_id": "AccountID",
	},
}

func TestUpdateBudget_RoundTrip_AllFieldsReachApplication(t *testing.T) {
	rec, h := newRecordingBudgetHandler()
	req := newFilledUpdateBudgetRequest(t)
	_, _ = h.UpdateBudget(ctxWithTenant(uuid.New()), req)
	protofields.Assert(t, req, &rec.got, budgetUpdateMatch)
}
