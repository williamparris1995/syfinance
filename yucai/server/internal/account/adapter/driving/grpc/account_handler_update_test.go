package grpc

import (
	"context"
	"errors"
	"testing"

	"github.com/google/uuid"
	"github.com/yucai/server/internal/account/application"
	authgrpc "github.com/yucai/server/internal/auth/adapter/driving/grpc"
	pb "github.com/yucai/server/internal/proto/account/v1"
	"github.com/yucai/server/internal/shared/testutil/protofields"
	"google.golang.org/protobuf/proto"
)

// F89 FR-7:账户更新处理函数。应用服务换成记录型的假实现,测试停在应用层门口。

// recordingAccountService 记下处理函数交来的应用层请求后返回一个错误,跳过响应映射。
type recordingAccountService struct {
	accountService
	got application.UpdateAccountRequest
}

func (r *recordingAccountService) UpdateAccount(_ context.Context, req application.UpdateAccountRequest) (*application.AccountDTO, error) {
	r.got = req
	return nil, errors.New("stop after capture")
}

func newRecordingAccountHandler() (*recordingAccountService, *AccountHandler) {
	rec := &recordingAccountService{}
	return rec, NewAccountHandler(rec)
}

func ctxWithTenant(tenantID uuid.UUID) context.Context {
	ctx := authgrpc.WithTenantID(context.Background(), tenantID)
	return authgrpc.WithUserID(ctx, uuid.New())
}

// newFilledUpdateAccountRequest 全字段置位;要是合法 UUID 的字符串字段(Fill 给的不是)在 Fill 之后覆盖。
func newFilledUpdateAccountRequest(t *testing.T) *pb.UpdateAccountRequest {
	t.Helper()
	req := &pb.UpdateAccountRequest{}
	if err := protofields.Fill(req); err != nil {
		t.Fatalf("Fill: %v", err)
	}
	req.Id = uuid.NewString()
	req.ParentId = proto.String(uuid.NewString())
	return req
}

// accountUpdateMatch:请求字段到应用层请求的对照。名称按名字转换对得上的不写;
// 账户更新的 37 个请求字段全部有去处,没有豁免项。
var accountUpdateMatch = protofields.Match{
	Alias: map[string]string{
		"id":        "AccountID",
		"parent_id": "ParentID",
	},
}

func TestUpdateAccount_RoundTrip_AllFieldsReachApplication(t *testing.T) {
	rec, h := newRecordingAccountHandler()
	req := newFilledUpdateAccountRequest(t)
	_, _ = h.UpdateAccount(ctxWithTenant(uuid.New()), req)
	protofields.Assert(t, req, &rec.got, accountUpdateMatch)
}
