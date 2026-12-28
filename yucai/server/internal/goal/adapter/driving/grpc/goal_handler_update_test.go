package grpc

import (
	"context"
	"errors"
	"testing"

	"github.com/google/uuid"
	"github.com/yucai/server/internal/goal/application"
	pb "github.com/yucai/server/internal/proto/goal/v1"
	"github.com/yucai/server/internal/shared/testutil/protofields"
)

// F89 FR-7:目标更新处理函数。应用服务换成记录型的假实现,测试停在应用层门口。

// recordingGoalService 记下处理函数交来的应用层请求后返回一个错误,跳过响应映射。
type recordingGoalService struct {
	goalService
	got application.UpdateGoalRequest
}

func (r *recordingGoalService) UpdateGoal(_ context.Context, req application.UpdateGoalRequest) (*application.GoalDTO, error) {
	r.got = req
	return nil, errors.New("stop after capture")
}

func newRecordingGoalHandler() (*recordingGoalService, *GoalHandler) {
	rec := &recordingGoalService{}
	return rec, NewGoalHandler(rec)
}

// newFilledUpdateGoalRequest 全字段置位;要是合法 UUID 或日期的字符串字段(Fill 给的不是)在 Fill 之后覆盖。
// 两个关联列表各放两条:一条元素看不出顺序被换。
func newFilledUpdateGoalRequest(t *testing.T) *pb.UpdateGoalRequest {
	t.Helper()
	req := &pb.UpdateGoalRequest{}
	if err := protofields.Fill(req); err != nil {
		t.Fatalf("Fill: %v", err)
	}
	req.Id = uuid.NewString()
	req.Deadline = "2026-03-31"
	req.LinkedAccountIds = []string{uuid.NewString(), uuid.NewString()}
	req.LinkedDebtIds = []string{uuid.NewString(), uuid.NewString()}
	return req
}

// goalUpdateMatch:请求字段到应用层请求的对照。8 个请求字段全部有去处,没有豁免项;
// 名称按名字转换对不上的只有 ID 结尾的三个。
var goalUpdateMatch = protofields.Match{
	Alias: map[string]string{
		"id":                 "ID",
		"linked_account_ids": "LinkedAccountIDs",
		"linked_debt_ids":    "LinkedDebtIDs",
	},
}

func TestUpdateGoal_RoundTrip_AllFieldsReachApplication(t *testing.T) {
	rec, h := newRecordingGoalHandler()
	req := newFilledUpdateGoalRequest(t)
	_, _ = h.UpdateGoal(withTenant(uuid.New()), req)
	protofields.Assert(t, req, &rec.got, goalUpdateMatch)
}
