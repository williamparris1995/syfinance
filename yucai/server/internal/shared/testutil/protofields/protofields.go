// Package protofields 是「全字段置位」往返测试的公共辅助(F89 FR-7):
// Fill 把请求的每个字段填成互不相同的非零值,Assert 逐字段核对应用层收到的对象。
// 只给测试用,不进业务代码。
package protofields

import (
	"errors"
	"fmt"
	"reflect"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"google.golang.org/protobuf/proto"
	"google.golang.org/protobuf/reflect/protoreflect"
)

// maxDepth 是 Fill 递归进嵌套消息的深度上限。
const maxDepth = 8

// Fill 把 msg 的每个字段填成互不相同的非零值,n 是字段在消息里的序号(从 1 起):
// string 写 "<字段名>_v<n>";整数写 n;浮点写 n + 0.5;bool 写 true;bytes 写字段名;
// 枚举取第一个非零取值;Timestamp 取 2026-01-01T00:00:00Z 加 n 分钟;repeated / map 放一个元素;
// 其他 message 递归(深度上限 8)。字符串字段其实是 UUID 或日期的,调用方在 Fill 之后自己覆盖。
func Fill(msg proto.Message) error {
	if msg == nil {
		return errors.New("protofields.Fill: msg is nil")
	}
	return fillMessage(msg.ProtoReflect(), 1)
}

func fillMessage(m protoreflect.Message, depth int) error {
	if depth > maxDepth {
		return nil
	}
	fields := m.Descriptor().Fields()
	for i := 0; i < fields.Len(); i++ {
		fd := fields.Get(i)
		n := i + 1
		// oneof 只填第一个成员:后填的会把先填的清掉。
		if od := fd.ContainingOneof(); od != nil && od.Fields().Get(0).FullName() != fd.FullName() {
			continue
		}
		switch {
		case fd.IsList():
			l := m.Mutable(fd).List()
			if isMessageKind(fd) {
				ev := m.NewField(fd).List().NewElement()
				if err := fillMessage(ev.Message(), depth+1); err != nil {
					return err
				}
				l.Append(ev)
			} else {
				l.Append(newValue(fd, n))
			}
		case fd.IsMap():
			mm := m.Mutable(fd).Map()
			if isMessageKind(fd.MapValue()) {
				ev := m.NewField(fd).Map().NewValue()
				if err := fillMessage(ev.Message(), depth+1); err != nil {
					return err
				}
				mm.Set(mapKey(fd, n), ev)
			} else {
				mm.Set(mapKey(fd, n), newValue(fd.MapValue(), n))
			}
		case isMessageKind(fd):
			sub := m.Mutable(fd).Message()
			if fd.Message().FullName() == "google.protobuf.Timestamp" {
				seconds := sub.Descriptor().Fields().ByName("seconds")
				if seconds != nil {
					sub.Set(seconds, protoreflect.ValueOfInt64(int64(n)*60))
				}
				continue
			}
			if err := fillMessage(sub, depth+1); err != nil {
				return err
			}
		default:
			m.Set(fd, newValue(fd, n))
		}
	}
	return nil
}

func isMessageKind(fd protoreflect.FieldDescriptor) bool {
	return fd.Kind() == protoreflect.MessageKind || fd.Kind() == protoreflect.GroupKind
}

// newValue 给标量或枚举字段造值;n 是序号。
func newValue(fd protoreflect.FieldDescriptor, n int) protoreflect.Value {
	switch fd.Kind() {
	case protoreflect.StringKind:
		return protoreflect.ValueOfString(fmt.Sprintf("%s_v%d", fd.Name(), n))
	case protoreflect.BytesKind:
		return protoreflect.ValueOfBytes([]byte(fd.Name()))
	case protoreflect.BoolKind:
		return protoreflect.ValueOfBool(true)
	case protoreflect.Int32Kind, protoreflect.Sint32Kind, protoreflect.Sfixed32Kind:
		return protoreflect.ValueOfInt32(int32(n))
	case protoreflect.Int64Kind, protoreflect.Sint64Kind, protoreflect.Sfixed64Kind:
		return protoreflect.ValueOfInt64(int64(n))
	case protoreflect.Uint32Kind, protoreflect.Fixed32Kind:
		return protoreflect.ValueOfUint32(uint32(n))
	case protoreflect.Uint64Kind, protoreflect.Fixed64Kind:
		return protoreflect.ValueOfUint64(uint64(n))
	case protoreflect.FloatKind:
		return protoreflect.ValueOfFloat32(float32(n) + 0.5)
	case protoreflect.DoubleKind:
		return protoreflect.ValueOfFloat64(float64(n) + 0.5)
	case protoreflect.EnumKind:
		return protoreflect.ValueOfEnum(firstNonZeroEnum(fd))
	default:
		return fd.Default()
	}
}

func firstNonZeroEnum(fd protoreflect.FieldDescriptor) protoreflect.EnumNumber {
	values := fd.Enum().Values()
	for i := 0; i < values.Len(); i++ {
		if values.Get(i).Number() != 0 {
			return values.Get(i).Number()
		}
	}
	return 0
}

func mapKey(fd protoreflect.FieldDescriptor, n int) protoreflect.MapKey {
	switch fd.MapKey().Kind() {
	case protoreflect.StringKind:
		return protoreflect.ValueOfString("k").MapKey()
	case protoreflect.BoolKind:
		return protoreflect.ValueOfBool(true).MapKey()
	case protoreflect.Uint32Kind, protoreflect.Fixed32Kind:
		return protoreflect.ValueOfUint32(uint32(n)).MapKey()
	case protoreflect.Uint64Kind, protoreflect.Fixed64Kind:
		return protoreflect.ValueOfUint64(uint64(n)).MapKey()
	default:
		return protoreflect.ValueOfInt64(int64(n)).MapKey()
	}
}

// Match 是对照规则,键都是请求里的字段路径(snake_case,嵌套用点号)。
type Match struct {
	// Alias 把请求字段路径映射到应用层字段路径(CamelCase,嵌套用点号);缺省按名字转换。
	Alias map[string]string
	// Exempt 是有意不映射的请求字段:路径 → 理由;理由为空直接判失败。
	Exempt map[string]string
	// Custom 是特殊相等判定:请求字段的值与应用层字段值怎么算相等。
	Custom map[string]func(want protoreflect.Value, got reflect.Value) bool
}

// Assert 逐字段核对:req 的每个非豁免字段都必须已置为非零值(Fill 之后仍是零说明没填上;
// 有 presence 且未置位的字段算「有意不发」,跳过),且 got(指向应用层的请求结构体)里
// 对应的字段与它相等。问题一次收集完再 t.Fatalf。
func Assert(t testing.TB, req proto.Message, got any, m Match) {
	t.Helper()
	var problems []string
	root := reflect.Indirect(reflect.ValueOf(got))
	compareMessage(req.ProtoReflect(), root, "", m, &problems)
	if len(problems) > 0 {
		t.Fatalf("请求字段没有全部到达应用层:\n- %s", strings.Join(problems, "\n- "))
	}
}

// compareMessage 逐字段比对 wantMsg 与应用层对象 gotVal(结构体)。prefix 是 wantMsg 在请求里的路径。
func compareMessage(wantMsg protoreflect.Message, gotVal reflect.Value, prefix string, m Match, problems *[]string) {
	fields := wantMsg.Descriptor().Fields()
	for i := 0; i < fields.Len(); i++ {
		fd := fields.Get(i)
		name := string(fd.Name())
		if prefix != "" {
			name = prefix + "." + name
		}
		if reason, ok := m.Exempt[name]; ok {
			if strings.TrimSpace(reason) == "" {
				*problems = append(*problems, fmt.Sprintf("%s: 在 Exempt 里却没有写理由", name))
			}
			continue
		}
		if fd.HasPresence() && !wantMsg.Has(fd) {
			continue // optional 未置位 = 有意不发
		}
		if !isSet(wantMsg, fd) {
			*problems = append(*problems, fmt.Sprintf("%s: 请求里未置位(Fill 之后仍是零值)", name))
			continue
		}
		want := wantMsg.Get(fd)
		target := m.Alias[name]
		if target == "" {
			target = toCamel(string(fd.Name()))
		}
		fv, ok := fieldByPath(gotVal, target)
		if !ok {
			*problems = append(*problems, fmt.Sprintf(
				"%s: 应用层对象里找不到对应字段 %q(名称不同写 Alias;有意不映射写进 Exempt 并给理由)", name, target))
			continue
		}
		if c, ok := m.Custom[name]; ok {
			if !c(want, fv) {
				*problems = append(*problems, fmt.Sprintf("%s: Custom 判定不相等(请求里是 %v)", name, want.Interface()))
			}
			continue
		}
		if err := equalValue(fd, want, fv, name, m, problems); err != nil {
			*problems = append(*problems, fmt.Sprintf("%s: %v(请求里是 %v)", name, err, want.Interface()))
		}
	}
}

// equalValue 比对一个请求字段与应用层字段;类型以字段描述符 fd 为准。嵌套消息与 repeated 元素沿用同一个 Match(路径接着往下写)。
func equalValue(fd protoreflect.FieldDescriptor, want protoreflect.Value, got reflect.Value, name string, m Match, problems *[]string) error {
	got, err := deref(got)
	if err != nil {
		return err
	}
	switch {
	case fd.IsList():
		l := want.List()
		if got.Kind() != reflect.Slice && got.Kind() != reflect.Array {
			return fmt.Errorf("类型对不上(应用层是 %s,请求里是 repeated)", got.Type())
		}
		if got.Len() != l.Len() {
			return fmt.Errorf("长度不相等(应用层 %d,请求 %d)", got.Len(), l.Len())
		}
		for i := 0; i < l.Len(); i++ {
			// 元素按单值比:fd 描述的是元素类型,不再是列表本身。
			if err := equalSingle(fd, l.Get(i), got.Index(i), name, m, problems); err != nil {
				return fmt.Errorf("第 %d 个:%w", i, err)
			}
		}
		return nil
	case fd.IsMap():
		return fmt.Errorf("不支持 map 字段,加 Custom")
	}
	return equalSingle(fd, want, got, name, m, problems)
}

// deref 解开指针与接口;空指针算不相等。
func deref(got reflect.Value) (reflect.Value, error) {
	for got.Kind() == reflect.Pointer || got.Kind() == reflect.Interface {
		if got.IsNil() {
			return reflect.Value{}, errors.New("应用层是空指针")
		}
		got = got.Elem()
	}
	return got, nil
}

// equalSingle 比对单个值:标量、枚举或消息。
func equalSingle(fd protoreflect.FieldDescriptor, want protoreflect.Value, got reflect.Value, name string, m Match, problems *[]string) error {
	got, err := deref(got)
	if err != nil {
		return err
	}
	switch fd.Kind() {
	case protoreflect.StringKind:
		return equalString(want.String(), got)
	case protoreflect.BoolKind:
		if got.Kind() != reflect.Bool {
			return fmt.Errorf("类型对不上(应用层是 %s)", got.Type())
		}
		if got.Bool() != want.Bool() {
			return errors.New("值不相等")
		}
		return nil
	case protoreflect.Int32Kind, protoreflect.Sint32Kind, protoreflect.Sfixed32Kind,
		protoreflect.Int64Kind, protoreflect.Sint64Kind, protoreflect.Sfixed64Kind:
		return equalInt(int64(want.Int()), got)
	case protoreflect.Uint32Kind, protoreflect.Fixed32Kind, protoreflect.Uint64Kind, protoreflect.Fixed64Kind:
		return equalInt(int64(want.Uint()), got)
	case protoreflect.EnumKind:
		return equalInt(int64(want.Enum()), got)
	case protoreflect.FloatKind, protoreflect.DoubleKind:
		switch got.Kind() {
		case reflect.Float32, reflect.Float64:
		default:
			return fmt.Errorf("类型对不上(应用层是 %s)", got.Type())
		}
		if got.Float() != want.Float() {
			return errors.New("值不相等")
		}
		return nil
	case protoreflect.BytesKind:
		if got.Kind() != reflect.Slice || got.Type().Elem().Kind() != reflect.Uint8 {
			return fmt.Errorf("类型对不上(应用层是 %s)", got.Type())
		}
		if string(got.Bytes()) != string(want.Bytes()) {
			return errors.New("值不相等")
		}
		return nil
	case protoreflect.MessageKind, protoreflect.GroupKind:
		if isTimestamp(fd) && got.Type() == timeType {
			return equalInstant(want.Message(), got.Interface().(time.Time))
		}
		if got.Kind() != reflect.Struct {
			return fmt.Errorf("类型对不上(应用层是 %s,请求里是 message)", got.Type())
		}
		before := len(*problems)
		compareMessage(want.Message(), got, name, m, problems)
		if len(*problems) > before {
			return errNested
		}
		return nil
	default:
		return fmt.Errorf("不支持的组合(请求里是 %s,应用层是 %s),加 Custom", fd.Kind(), got.Type())
	}
}

// errNested 只表示嵌套里有不相等;具体问题已经记进 problems。
var errNested = errors.New("嵌套字段不相等")

var timeType = reflect.TypeOf(time.Time{})

// isTimestamp 判断请求字段是不是 google.protobuf.Timestamp。
func isTimestamp(fd protoreflect.FieldDescriptor) bool {
	return fd.Kind() == protoreflect.MessageKind && fd.Message().FullName() == "google.protobuf.Timestamp"
}

// equalInstant 按时刻比较:Timestamp 请求字段对应用层的 time.Time。
func equalInstant(want protoreflect.Message, got time.Time) error {
	fields := want.Descriptor().Fields()
	sec := want.Get(fields.ByName("seconds")).Int()
	nanos := want.Get(fields.ByName("nanos")).Int()
	if !time.Unix(sec, nanos).Equal(got) {
		return fmt.Errorf("时刻不相等(应用层是 %s)", got.Format(time.RFC3339Nano))
	}
	return nil
}

func equalString(want string, got reflect.Value) error {
	t := got.Type()
	if t == reflect.TypeOf(uuid.UUID{}) {
		if got.Interface().(uuid.UUID).String() != want {
			return errors.New("值不相等(uuid)")
		}
		return nil
	}
	if t == reflect.TypeOf(time.Time{}) {
		a, err := time.Parse("2006-01-02", want)
		if err != nil {
			return fmt.Errorf("请求里的 %q 不是 2006-01-02 格式的日期", want)
		}
		b := got.Interface().(time.Time)
		if a.Year() != b.Year() || a.Month() != b.Month() || a.Day() != b.Day() {
			return errors.New("日期不相等")
		}
		return nil
	}
	if t.Kind() != reflect.String {
		return fmt.Errorf("类型对不上(应用层是 %s)", t)
	}
	if got.String() != want {
		return errors.New("值不相等")
	}
	return nil
}

func equalInt(want int64, got reflect.Value) error {
	switch got.Kind() {
	case reflect.Int, reflect.Int8, reflect.Int16, reflect.Int32, reflect.Int64:
	case reflect.Uint, reflect.Uint8, reflect.Uint16, reflect.Uint32, reflect.Uint64:
		if got.Uint() != uint64(want) {
			return errors.New("值不相等")
		}
		return nil
	default:
		return fmt.Errorf("类型对不上(应用层是 %s)", got.Type())
	}
	if got.Int() != want {
		return errors.New("值不相等")
	}
	return nil
}

func isSet(m protoreflect.Message, fd protoreflect.FieldDescriptor) bool {
	v := m.Get(fd)
	switch {
	case fd.IsList():
		return v.List().Len() > 0
	case fd.IsMap():
		return v.Map().Len() > 0
	case isMessageKind(fd):
		return m.Has(fd)
	case fd.Kind() == protoreflect.StringKind:
		return v.String() != ""
	case fd.Kind() == protoreflect.BytesKind:
		return len(v.Bytes()) > 0
	case fd.Kind() == protoreflect.BoolKind:
		return v.Bool()
	case fd.Kind() == protoreflect.EnumKind:
		return v.Enum() != 0
	case fd.Kind() == protoreflect.FloatKind || fd.Kind() == protoreflect.DoubleKind:
		return v.Float() != 0
	default:
		// 按种类读:有符号字段读 Uint() 会 panic,零值上短路求值拦不住。
		switch fd.Kind() {
		case protoreflect.Uint32Kind, protoreflect.Fixed32Kind, protoreflect.Uint64Kind, protoreflect.Fixed64Kind:
			return v.Uint() != 0
		default:
			return v.Int() != 0
		}
	}
}

// fieldByPath 按点号路径在结构体里逐级取字段;指针与接口沿途解引用。
func fieldByPath(v reflect.Value, path string) (reflect.Value, bool) {
	for _, part := range strings.Split(path, ".") {
		for v.Kind() == reflect.Pointer || v.Kind() == reflect.Interface {
			if v.IsNil() {
				return reflect.Value{}, false
			}
			v = v.Elem()
		}
		if v.Kind() != reflect.Struct {
			return reflect.Value{}, false
		}
		v = v.FieldByName(part)
		if !v.IsValid() {
			return reflect.Value{}, false
		}
	}
	return v, true
}

// toCamel 把 snake_case 转成 CamelCase;常见缩写(ID、URL 等)不在这里特判,交给 Alias。
func toCamel(s string) string {
	parts := strings.Split(s, "_")
	var b strings.Builder
	for _, p := range parts {
		if p == "" {
			continue
		}
		b.WriteString(strings.ToUpper(p[:1]))
		b.WriteString(p[1:])
	}
	return b.String()
}
