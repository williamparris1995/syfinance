package protofields

import (
	"fmt"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	accountpb "github.com/yucai/server/internal/proto/account/v1"
	budgetpb "github.com/yucai/server/internal/proto/budget/v1"
	pb "github.com/yucai/server/internal/proto/debt/v1"
	"google.golang.org/protobuf/proto"
	"google.golang.org/protobuf/reflect/protoreflect"
)

// F89 FR-7:公共辅助的自测。用债务更新请求当样本,镜像结构体照
// application.UpdateDebtRequest 的字段名与类型,只留要核对的几个。

type mirrorDebtUpdate struct {
	ID                  uuid.UUID
	Counterparty        string
	InterestRate        float64
	Version             int64
	Contact             string
	InterestWaivedCents *int64
	CollectionAccountID *uuid.UUID
	DueDate             *time.Time
	AmortizationMethod  int
	Cycle               int
}

// testExempt 是样本请求里镜像结构体没有的字段(与辅助件无关,只是让样本小一点)。
var testExempt = map[string]string{
	"subtype":           "样本不含",
	"contract_ref":      "样本不含",
	"guarantor_name":    "样本不含",
	"guarantor_contact": "样本不含",
	"term_periods":      "样本不含",
	"interval":          "样本不含",
	"weekday_mask":      "样本不含",
	"monthly_mode":      "样本不含",
	"nth":               "样本不含",
}

func testMatch() Match {
	return Match{
		Alias:  map[string]string{"id": "ID", "collection_account_id": "CollectionAccountID"},
		Exempt: testExempt,
	}
}

func newSampleRequest(t *testing.T) *pb.UpdateDebtRequest {
	t.Helper()
	req := &pb.UpdateDebtRequest{}
	if err := Fill(req); err != nil {
		t.Fatalf("Fill: %v", err)
	}
	req.Id = uuid.NewString()
	req.CollectionAccountId = uuid.NewString()
	req.DueDate = "2026-02-03"
	return req
}

func faithfulMirror(t *testing.T, req *pb.UpdateDebtRequest) mirrorDebtUpdate {
	t.Helper()
	id, err := uuid.Parse(req.Id)
	if err != nil {
		t.Fatalf("parse id: %v", err)
	}
	ca, err := uuid.Parse(req.CollectionAccountId)
	if err != nil {
		t.Fatalf("parse collection account: %v", err)
	}
	due, err := time.Parse("2006-01-02", req.DueDate)
	if err != nil {
		t.Fatalf("parse due date: %v", err)
	}
	waiver := int64(*req.InterestWaivedCents)
	return mirrorDebtUpdate{
		ID:                  id,
		Counterparty:        req.Counterparty,
		InterestRate:        req.InterestRate,
		Version:             req.Version,
		Contact:             req.Contact,
		InterestWaivedCents: &waiver,
		CollectionAccountID: &ca,
		DueDate:             &due,
		AmortizationMethod:  int(req.AmortizationMethod),
		Cycle:               int(req.Cycle),
	}
}

// recordingTB 记下 Fatalf 的内容,让「应该失败」的用例能断言失败信息。
type recordingTB struct {
	testing.TB
	failures []string
}

func (r *recordingTB) Fatalf(format string, args ...any) {
	r.failures = append(r.failures, fmt.Sprintf(format, args...))
}

func (r *recordingTB) Helper() {}

func TestFill_SetsEveryFieldNonZero(t *testing.T) {
	req := &pb.UpdateDebtRequest{}
	if err := Fill(req); err != nil {
		t.Fatalf("Fill: %v", err)
	}
	empty := (&pb.UpdateDebtRequest{}).ProtoReflect()
	m := req.ProtoReflect()
	fields := m.Descriptor().Fields()
	for i := 0; i < fields.Len(); i++ {
		fd := fields.Get(i)
		got := m.Get(fd).Interface()
		if fd.HasPresence() && !m.Has(fd) {
			t.Errorf("%s: 有 presence 却未置位", fd.Name())
		}
		if fd.IsList() || fd.IsMap() {
			size := m.Get(fd).List().Len()
			if fd.IsMap() {
				size = m.Get(fd).Map().Len()
			}
			if size == 0 {
				t.Errorf("%s: repeated 却是空的", fd.Name())
			}
			continue
		}
		if fmt.Sprint(got) == fmt.Sprint(empty.Get(fd).Interface()) {
			t.Errorf("%s: 仍是零值 %v", fd.Name(), got)
		}
	}
	// 互不相同:把全部标量值的字符串形式收起来,不应有重复。bool 恒为 true、
	// 枚举都取第一个非零取值,这两类不参与。
	seen := map[string]bool{}
	for i := 0; i < fields.Len(); i++ {
		fd := fields.Get(i)
		if fd.IsList() || fd.IsMap() || fd.Kind() == protoreflect.MessageKind {
			continue
		}
		key := fmt.Sprintf("%s:%v", fd.Kind(), m.Get(fd).Interface())
		if fd.Kind() == protoreflect.BoolKind || fd.Kind() == protoreflect.EnumKind {
			continue
		}
		if seen[key] {
			t.Errorf("%s: 值 %v 与别的字段重复", fd.Name(), key)
		}
		seen[key] = true
	}
}

func TestAssert_PassesOnFaithfulCopy(t *testing.T) {
	req := newSampleRequest(t)
	m := faithfulMirror(t, req)
	rec := &recordingTB{}
	Assert(rec, req, &m, testMatch())
	if len(rec.failures) != 0 {
		t.Fatalf("不应失败,却报了:\n%s", strings.Join(rec.failures, "\n"))
	}
}

func TestAssert_NamesTheMissingField(t *testing.T) {
	req := newSampleRequest(t)
	m := faithfulMirror(t, req)
	m.InterestWaivedCents = nil
	rec := &recordingTB{}
	Assert(rec, req, &m, testMatch())
	joined := strings.Join(rec.failures, "\n")
	if !strings.Contains(joined, "interest_waived_cents") {
		t.Fatalf("失败信息应点名 interest_waived_cents,实际:\n%s", joined)
	}
}

func TestAssert_AliasAndExempt(t *testing.T) {
	req := newSampleRequest(t)
	m := faithfulMirror(t, req)

	t.Run("Alias 生效", func(t *testing.T) {
		rec := &recordingTB{}
		Assert(rec, req, &m, testMatch())
		if len(rec.failures) != 0 {
			t.Fatalf("不应失败,却报了:\n%s", strings.Join(rec.failures, "\n"))
		}
	})

	t.Run("没有 Alias 时按名字找不到 ID", func(t *testing.T) {
		rec := &recordingTB{}
		Assert(rec, req, &m, Match{Exempt: testExempt})
		joined := strings.Join(rec.failures, "\n")
		if !strings.Contains(joined, "id") {
			t.Fatalf("失败信息应提到 id,实际:\n%s", joined)
		}
	})

	t.Run("Exempt 的理由为空判失败", func(t *testing.T) {
		ex := map[string]string{}
		for k, v := range testExempt {
			ex[k] = v
		}
		ex["interval"] = ""
		rec := &recordingTB{}
		Assert(rec, req, &m, Match{Alias: testMatch().Alias, Exempt: ex})
		joined := strings.Join(rec.failures, "\n")
		if !strings.Contains(joined, "interval") || !strings.Contains(joined, "理由") {
			t.Fatalf("失败信息应指出 interval 缺理由,实际:\n%s", joined)
		}
	})

	t.Run("请求里没置位的字段判失败", func(t *testing.T) {
		req2 := newSampleRequest(t)
		req2.Contact = ""
		rec := &recordingTB{}
		Assert(rec, req2, &m, testMatch())
		joined := strings.Join(rec.failures, "\n")
		if !strings.Contains(joined, "contact") || !strings.Contains(joined, "未置位") {
			t.Fatalf("失败信息应指出 contact 未置位,实际:\n%s", joined)
		}
	})
}

func TestAssert_Conversions(t *testing.T) {
	req := newSampleRequest(t)

	t.Run("uuid 不相等判失败", func(t *testing.T) {
		m := faithfulMirror(t, req)
		m.CollectionAccountID = new(uuid.UUID)
		rec := &recordingTB{}
		Assert(rec, req, &m, testMatch())
		if !strings.Contains(strings.Join(rec.failures, "\n"), "collection_account_id") {
			t.Fatalf("应报 collection_account_id,实际:%v", rec.failures)
		}
	})

	t.Run("日期比到日:同一天不同时刻算相等", func(t *testing.T) {
		m := faithfulMirror(t, req)
		due, _ := time.Parse("2006-01-02 15:04", "2026-02-03 23:59")
		m.DueDate = &due
		rec := &recordingTB{}
		Assert(rec, req, &m, testMatch())
		if len(rec.failures) != 0 {
			t.Fatalf("不应失败,却报了:%v", rec.failures)
		}
	})

	t.Run("日期差一天判失败", func(t *testing.T) {
		m := faithfulMirror(t, req)
		due, _ := time.Parse("2006-01-02", "2026-02-04")
		m.DueDate = &due
		rec := &recordingTB{}
		Assert(rec, req, &m, testMatch())
		if !strings.Contains(strings.Join(rec.failures, "\n"), "due_date") {
			t.Fatalf("应报 due_date,实际:%v", rec.failures)
		}
	})

	t.Run("枚举号对整数常量按数值", func(t *testing.T) {
		m := faithfulMirror(t, req)
		m.Cycle = int(req.Cycle) + 1
		rec := &recordingTB{}
		Assert(rec, req, &m, testMatch())
		if !strings.Contains(strings.Join(rec.failures, "\n"), "cycle") {
			t.Fatalf("应报 cycle,实际:%v", rec.failures)
		}
	})

	t.Run("空指针对已置位字段判失败", func(t *testing.T) {
		m := faithfulMirror(t, req)
		m.InterestWaivedCents = nil
		rec := &recordingTB{}
		Assert(rec, req, &m, testMatch())
		if !strings.Contains(strings.Join(rec.failures, "\n"), "interest_waived_cents") {
			t.Fatalf("应报 interest_waived_cents,实际:%v", rec.failures)
		}
	})

	t.Run("可空请求字段未置位时跳过", func(t *testing.T) {
		req2 := newSampleRequest(t)
		m := faithfulMirror(t, req2)
		req2.InterestWaivedCents = nil
		m.InterestWaivedCents = nil
		rec := &recordingTB{}
		Assert(rec, req2, &m, testMatch())
		// 有 presence 的字段未置位 = 有意不发:不要求置位,也不核对。
		if len(rec.failures) != 0 {
			t.Fatalf("不应失败,却报了:%v", rec.failures)
		}
	})

	t.Run("Timestamp 对 time.Time 按时刻相等", func(t *testing.T) {
		req := &accountpb.UpdateAccountRequest{}
		if err := Fill(req); err != nil {
			t.Fatalf("Fill: %v", err)
		}
		opening := req.OpeningDate.AsTime()
		m := mirrorAccountOpening{OpeningDate: &opening}
		rec := &recordingTB{}
		Assert(rec, req, &m, Match{Exempt: onlyField(req, "opening_date")})
		if len(rec.failures) != 0 {
			t.Fatalf("不应失败,却报了:\n%s", strings.Join(rec.failures, "\n"))
		}
	})

	t.Run("Timestamp 差一秒判失败", func(t *testing.T) {
		req := &accountpb.UpdateAccountRequest{}
		if err := Fill(req); err != nil {
			t.Fatalf("Fill: %v", err)
		}
		opening := req.OpeningDate.AsTime().Add(time.Second)
		m := mirrorAccountOpening{OpeningDate: &opening}
		rec := &recordingTB{}
		Assert(rec, req, &m, Match{Exempt: onlyField(req, "opening_date")})
		if !strings.Contains(strings.Join(rec.failures, "\n"), "opening_date") {
			t.Fatalf("应报 opening_date,实际:%v", rec.failures)
		}
	})
}

// mirrorBudgetItems 是样本请求里 repeated 条目的镜像(应用层是元素结构体的切片)。
type mirrorBudgetItems struct {
	Items []mirrorBudgetItem
}

type mirrorBudgetItem struct {
	AccountID          uuid.UUID
	PlannedAmountCents int64
	Notes              string
}

func newBudgetItemsRequest(t *testing.T) *budgetpb.UpdateBudgetRequest {
	t.Helper()
	req := &budgetpb.UpdateBudgetRequest{}
	if err := Fill(req); err != nil {
		t.Fatalf("Fill: %v", err)
	}
	req.Items = nil
	for _, note := range []string{"第一条", "第二条"} {
		req.Items = append(req.Items, &budgetpb.BudgetItemInput{
			AccountId:          uuid.NewString(),
			PlannedAmountCents: int64(100 + len(req.Items)),
			Notes:              note,
		})
	}
	return req
}

func faithfulBudgetItems(req *budgetpb.UpdateBudgetRequest) mirrorBudgetItems {
	var m mirrorBudgetItems
	for _, it := range req.Items {
		id, err := uuid.Parse(it.AccountId)
		if err != nil {
			panic(err)
		}
		m.Items = append(m.Items, mirrorBudgetItem{
			AccountID:          id,
			PlannedAmountCents: it.PlannedAmountCents,
			Notes:              it.Notes,
		})
	}
	return m
}

func budgetItemsMatch() Match {
	return Match{
		Alias:  map[string]string{"items.account_id": "AccountID"},
		Exempt: onlyField(&budgetpb.UpdateBudgetRequest{}, "items"),
	}
}

func TestAssert_RepeatedElements(t *testing.T) {
	t.Run("repeated 元素逐个核对通过", func(t *testing.T) {
		req := newBudgetItemsRequest(t)
		m := faithfulBudgetItems(req)
		rec := &recordingTB{}
		Assert(rec, req, &m, budgetItemsMatch())
		if len(rec.failures) != 0 {
			t.Fatalf("不应失败,却报了:\n%s", strings.Join(rec.failures, "\n"))
		}
	})

	t.Run("第二个元素的备注不同判失败", func(t *testing.T) {
		req := newBudgetItemsRequest(t)
		m := faithfulBudgetItems(req)
		m.Items[1].Notes = "改过"
		rec := &recordingTB{}
		Assert(rec, req, &m, budgetItemsMatch())
		if !strings.Contains(strings.Join(rec.failures, "\n"), "items.notes") {
			t.Fatalf("应报 items.notes,实际:%v", rec.failures)
		}
	})

	t.Run("元素顺序被换判失败", func(t *testing.T) {
		req := newBudgetItemsRequest(t)
		m := faithfulBudgetItems(req)
		m.Items[0], m.Items[1] = m.Items[1], m.Items[0]
		rec := &recordingTB{}
		Assert(rec, req, &m, budgetItemsMatch())
		if len(rec.failures) == 0 {
			t.Fatalf("顺序被换应判失败")
		}
	})

	t.Run("长度不同判失败", func(t *testing.T) {
		req := newBudgetItemsRequest(t)
		m := faithfulBudgetItems(req)
		m.Items = m.Items[:1]
		rec := &recordingTB{}
		Assert(rec, req, &m, budgetItemsMatch())
		if !strings.Contains(strings.Join(rec.failures, "\n"), "items") || !strings.Contains(strings.Join(rec.failures, "\n"), "长度") {
			t.Fatalf("应报 items 长度不相等,实际:%v", rec.failures)
		}
	})
}

// mirrorAccountOpening 是样本请求里 Timestamp 字段的镜像(应用层是 *time.Time)。
type mirrorAccountOpening struct {
	OpeningDate *time.Time
}

// onlyField 生成「只核对这一个字段」的 Exempt,其余字段都算样本不含。
func onlyField(msg proto.Message, keep string) map[string]string {
	ex := map[string]string{}
	fields := msg.ProtoReflect().Descriptor().Fields()
	for i := 0; i < fields.Len(); i++ {
		n := string(fields.Get(i).Name())
		if n != keep {
			ex[n] = "样本不含"
		}
	}
	return ex
}

func TestIsSet_ZeroIntDoesNotPanic(t *testing.T) {
	// 没有 presence 的整数零值 = 未置位;早先的写法在零值上会接着读 Uint(),int 字段一读就 panic。
	req := &accountpb.UpdateAccountRequest{}
	m := req.ProtoReflect()
	for _, name := range []string{"credit_limit_cents", "version"} {
		fd := m.Descriptor().Fields().ByName(protoreflect.Name(name))
		if isSet(m, fd) {
			t.Errorf("%s: 零值应判未置位", name)
		}
	}
	// 嵌套 Timestamp 里 Fill 只写 seconds、nanos 留 0:同样不能 panic。
	filled := &accountpb.UpdateAccountRequest{}
	if err := Fill(filled); err != nil {
		t.Fatalf("Fill: %v", err)
	}
	openingFd := filled.ProtoReflect().Descriptor().Fields().ByName("opening_date")
	nanos := openingFd.Message().Fields().ByName("nanos")
	if isSet(filled.ProtoReflect().Get(openingFd).Message(), nanos) {
		t.Errorf("nanos: 零值应判未置位")
	}
}
