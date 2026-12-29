# ERD CareNest — gia đình và chăm sóc tại nhà

Supabase Cloud dùng PostgreSQL. **Có sẵn** là `auth.users` do Supabase Auth quản lý, ký hiệu `auth_users` trong hình. **Dự kiến** là 11 bảng còn lại trong schema `public`. Bảng kỹ thuật `app_metadata` đã có, không tham gia các quan hệ này. Đây là thiết kế, chưa phải migration.

## Sơ đồ quan hệ

[Bản DBML cho dbdiagram.io](erd.dbml). PK là khóa chính, FK là khóa ngoại và UK là UNIQUE đơn. Khóa ghép và UNIQUE có điều kiện được giải thích bên dưới. `||` là đúng một, `|o` bên trái hoặc `o|` bên phải là không hoặc một, `o{` là không hoặc nhiều, `|{` là ít nhất một.

`NOT NULL` bắt buộc, `NULL` cho phép trống. Khi chưa có quy định cụ thể, tính bắt buộc là đề xuất thiết kế, đặc biệt với thông tin hồ sơ ngoài họ tên. Trên 11 bảng dự kiến, máy chủ ghi `created_at` lúc tạo và `updated_at` lúc tạo hoặc cập nhật.

```mermaid
erDiagram
    auth_users ||..o{ family_members : "tham gia"
    families ||..|{ family_members : "có thành viên"
    families ||..o{ family_invitations : "phát hành"
    family_members ||..o{ family_invitations : "tạo lời mời"
    auth_users |o..o{ family_invitations : "nhận lời"
    elderly_profiles |o..o{ family_invitations : "được chọn khi mời"
    families ||..o{ elderly_profiles : "quản lý"
    family_members |o..o| elderly_profiles : "liên kết"
    family_members ||..o{ care_assignments : "nhận chăm sóc"
    family_members ||..o{ care_assignments : "thực hiện phân công"
    elderly_profiles ||..o{ care_assignments : "được chăm sóc"
    elderly_profiles ||..o{ medications : "dùng thuốc"
    medications ||..o{ medication_schedules : "có lịch"
    medication_schedules ||..|{ medication_schedule_times : "gồm giờ uống"
    medication_schedule_times ||..o{ medication_logs : "phát sinh"
    family_members |o..o{ medication_logs : "xác nhận"
    elderly_profiles ||..o{ appointments : "có lịch khám"
    elderly_profiles ||..o{ care_journals : "có nhật ký"
    family_members ||..o{ care_journals : "viết"

    auth_users {
        uuid id PK "NOT NULL"
    }
    families {
        uuid id PK "NOT NULL"
        text name "NOT NULL"
        timestamptz dissolved_at "NULL"
        timestamptz created_at "NOT NULL"
        timestamptz updated_at "NOT NULL"
    }
    family_members {
        uuid id PK "NOT NULL"
        uuid family_id FK "NOT NULL"
        uuid user_id FK "NOT NULL"
        text role "NOT NULL"
        timestamptz left_at "NULL"
        timestamptz created_at "NOT NULL"
        timestamptz updated_at "NOT NULL"
    }
    family_invitations {
        uuid id PK "NOT NULL"
        uuid family_id FK "NOT NULL"
        uuid invited_by_member_id FK "NOT NULL"
        uuid elderly_profile_id FK "NULL"
        text invited_role "NOT NULL"
        text code_hash UK "NOT NULL"
        timestamptz created_at "NOT NULL"
        timestamptz expires_at "NOT NULL"
        timestamptz revoked_at "NULL"
        timestamptz used_at "NULL"
        uuid accepted_by_user_id FK "NULL"
        timestamptz updated_at "NOT NULL"
    }
    elderly_profiles {
        uuid id PK "NOT NULL"
        uuid family_id FK "NOT NULL"
        uuid linked_member_id FK, UK "NULL"
        text full_name "NOT NULL"
        date birth_date "NULL"
        text gender "NULL"
        text photo_path "NULL"
        text address "NULL"
        text phone "NULL"
        text blood_type "NULL"
        text underlying_conditions "NULL"
        text allergies "NULL"
        text health_notes "NULL"
        timestamptz deleted_at "NULL"
        timestamptz created_at "NOT NULL"
        timestamptz updated_at "NOT NULL"
    }
    care_assignments {
        uuid id PK "NOT NULL"
        uuid caregiver_member_id FK "NOT NULL"
        uuid elderly_profile_id FK "NOT NULL"
        uuid assigned_by_member_id FK "NOT NULL"
        timestamptz assigned_at "NOT NULL"
        timestamptz revoked_at "NULL"
        timestamptz created_at "NOT NULL"
        timestamptz updated_at "NOT NULL"
    }
    medications {
        uuid id PK "NOT NULL"
        uuid elderly_profile_id FK "NOT NULL"
        text name "NOT NULL"
        text dosage "NOT NULL"
        timestamptz created_at "NOT NULL"
        timestamptz updated_at "NOT NULL"
    }
    medication_schedules {
        uuid id PK "NOT NULL"
        uuid medication_id FK "NOT NULL"
        smallint[] weekdays "NOT NULL"
        date start_date "NOT NULL"
        date end_date "NULL"
        text time_zone "NOT NULL · Asia/Ho_Chi_Minh"
        timestamptz retired_at "NULL"
        timestamptz created_at "NOT NULL"
        timestamptz updated_at "NOT NULL"
    }
    medication_schedule_times {
        uuid id PK "NOT NULL"
        uuid schedule_id FK "NOT NULL"
        time dose_time "NOT NULL"
        timestamptz created_at "NOT NULL"
        timestamptz updated_at "NOT NULL"
    }
    medication_logs {
        uuid id PK "NOT NULL"
        uuid schedule_time_id FK "NOT NULL"
        timestamptz scheduled_at "NOT NULL"
        text status "NOT NULL"
        timestamptz taken_at "NULL"
        uuid confirmed_by_member_id FK "NULL"
        timestamptz created_at "NOT NULL"
        timestamptz updated_at "NOT NULL"
    }
    appointments {
        uuid id PK "NOT NULL"
        uuid elderly_profile_id FK "NOT NULL"
        timestamptz scheduled_at "NOT NULL"
        text location "NOT NULL"
        text content "NOT NULL"
        text status "NOT NULL"
        timestamptz created_at "NOT NULL"
        timestamptz updated_at "NOT NULL"
    }
    care_journals {
        uuid id PK "NOT NULL"
        uuid elderly_profile_id FK "NOT NULL"
        uuid author_member_id FK "NOT NULL"
        text content "NOT NULL"
        timestamptz created_at "NOT NULL"
        timestamptz updated_at "NOT NULL"
    }
```

## Trách nhiệm và ràng buộc

### Gia đình

- **auth.users** định danh tài khoản. **families** xác định ranh giới dữ liệu. **family_members** nối hai bảng theo quan hệ nhiều–nhiều. Mỗi hàng gắn đúng một tài khoản với một gia đình và một vai trò `owner`, `caregiver` hoặc `elderly`. Một tài khoản có thể giữ vai trò khác nhau giữa các gia đình.
- Trong gia đình đang hoạt động, UNIQUE `(family_id, user_id)` cho thành viên chưa rời. UNIQUE `(family_id)` với thành viên đang hoạt động có vai trò `owner` bảo đảm tối đa một trưởng gia đình. Để bảo đảm **đúng một**, tạo gia đình cùng owner và chuyển quyền trong giao dịch nguyên tử, khóa gia đình khi chuyển. Owner phải chuyển quyền trước khi rời nếu gia đình tiếp tục hoạt động. Giải tán chấm dứt quyền truy cập và hiệu lực lời mời. Sơ đồ tính cả hàng thành viên lịch sử.
- Chỉ chuyển quyền cho caregiver đang hoạt động trong chính gia đình đó. Owner cũ trở thành caregiver nếu ở lại, hoặc ghi nhận rời gia đình trong cùng giao dịch.
- **family_invitations** do owner tạo. Chỉ mời caregiver hoặc elderly. Với elderly, owner bắt buộc chọn một hồ sơ chưa xóa, chưa liên kết trong cùng gia đình. Với caregiver, `elderly_profile_id` phải trống.
- Mã và QR dùng chung một bí mật, chỉ lưu giá trị băm duy nhất. Lời mời hết hạn đúng 24 giờ sau khi tạo. Chỉ owner được thu hồi lời mời chưa dùng. Đề xuất lưu `revoked_at` riêng, loại trừ trường hợp vừa thu hồi vừa sử dụng. Khi nhận, khóa lời mời và hồ sơ liên quan, kiểm tra lại hạn, trạng thái chưa dùng và chưa thu hồi, gia đình, vai trò và điều kiện liên kết. Ghi thành viên, tự động liên kết hồ sơ elderly, điền đồng thời `used_at` và `accepted_by_user_id` trong một giao dịch. Từ chối yêu cầu cạnh tranh nếu mã đã dùng hoặc hồ sơ đã có người liên kết.

### Hồ sơ

**elderly_profiles** thuộc đúng một gia đình. Một hồ sơ liên kết 0 hoặc 1 thành viên elderly cùng gia đình, một thành viên liên kết 0 hoặc 1 hồ sơ. UNIQUE `linked_member_id` cho phép nhiều giá trị NULL trong PostgreSQL. Vì mỗi thành viên thuộc một gia đình nên giới hạn này không cản cùng tài khoản tham gia gia đình khác. Ảnh nằm trong Supabase Storage, hồ sơ giữ đường dẫn.

### Phân công chăm sóc

**care_assignments** nối nhiều caregiver với nhiều hồ sơ. Mỗi bên có thể chưa có phân công. Hai đường từ thành viên lần lượt chỉ người nhận và owner giao việc. Gia đình được xác định qua hồ sơ. Phân công không thay thế liên kết tài khoản elderly.

**UNIQUE có điều kiện** trên `(caregiver_member_id, elderly_profile_id)` khi `revoked_at` trống. Mỗi lần phân công lại tạo hàng mới. **CHECK** thời điểm thu hồi nếu có không trước thời điểm phân công.

Chỉ owner đang hoạt động được phân công hoặc thu hồi. Khi tạo, đối chiếu người phân công với phiên đăng nhập, kiểm tra người nhận là caregiver đang hoạt động và cả hai thành viên thuộc gia đình của hồ sơ. Không suy ra quyền từ người phân công trong quá khứ. Khi thu hồi, quyền quản lý theo phân công mất ngay, quyền xem của thành viên còn hoạt động vẫn giữ nguyên. Xem [ma trận quyền](permissions.md).

### Thuốc và lịch uống

- **medications** thuộc một hồ sơ. **medication_schedules** xác định khoảng ngày tính cả hai đầu, `end_date` trống cho thuốc dài hạn hoặc không trước `start_date`. Đề xuất tập thứ ISO không rỗng, không lặp, từ 1 đến 7. Múi giờ mặc định `Asia/Ho_Chi_Minh`.
- **medication_schedule_times** lưu ít nhất một giờ địa phương mỗi lịch. UNIQUE `(schedule_id, dose_time)`. Khi lưu, khóa theo thuốc và kiểm tra cả các lịch khác của cùng thuốc. Xét khoảng ngày giao nhau, ngày trong tuần và giờ quy đổi theo múi giờ, kể cả lịch không có ngày kết thúc. Từ chối hai lần trùng thời điểm thực tế, kể cả khi chưa theo dõi xác nhận.
- Khi sửa, kết thúc hiệu lực lịch cũ tại `retired_at` và tạo lịch cùng khung giờ mới từ mốc thay đổi. Lịch cũ chỉ áp dụng trước mốc này. Giữ nguyên khóa, khung giờ và các lần đã phát sinh trong quá khứ. Chỉ lập lại các lần tương lai bị ảnh hưởng.
- **medication_logs** lưu từng lần uống theo `scheduled_at` tuyệt đối. UNIQUE `(schedule_time_id, scheduled_at)` chống sinh trùng trong khung giờ. Khóa này không thay thế kiểm tra trùng xuyên lịch. Khi tạo lần uống, kiểm tra lại theo thuốc và thời điểm trong cùng giao dịch khóa thuốc.

### Xác nhận và hủy

- Không có tài khoản liên kết thì không theo dõi xác nhận hoặc tính bỏ lỡ. Chỉ chính elderly đang liên kết được chuyển `pending` sang `taken` trong khoảng từ giờ dự kiến đến đúng 60 phút sau, tính cả hai đầu theo giờ máy chủ. Không xác nhận sớm. Quá 60 phút chưa xác nhận thì chuyển sang `missed`, kể cả khi tác vụ nền chạy trễ. Chỉ `taken` có cả người xác nhận và thời gian xác nhận. Chuyển trạng thái nguyên tử từ `pending` để chống xác nhận hai lần.
- Xóa mềm bằng `deleted_at` hoặc hủy liên kết bằng cách bỏ `linked_member_id` đều dừng nhắc và hủy các lần đang chờ. **Đề xuất kỹ thuật** là khóa hồ sơ, xử lý các lần đã quá hạn theo mốc thời gian, sau đó loại bỏ riêng các hàng còn `pending` trong giao dịch. Hủy cả thông báo đã lên lịch và kiểm tra lại trước khi gửi. Không thêm trạng thái thứ tư, không tính lần hủy là bỏ lỡ. Giữ nguyên `taken`, `missed` và người đã xác nhận.
- Khi khôi phục, bỏ dấu xóa và chỉ áp dụng lịch còn hiệu lực cho thời điểm tương lai. Không tạo bù lần cũ. Chỉ theo dõi xác nhận trở lại nếu liên kết hợp lệ.

### Lịch khám và nhật ký

- **appointments** gắn thời điểm, địa điểm và nội dung khám với một hồ sơ. Trạng thái thuộc `upcoming`, `completed`, `cancelled`.
- **care_journals** lưu nội dung văn bản không rỗng cho một hồ sơ. Owner được viết cho hồ sơ trong gia đình. Caregiver chỉ được viết cho hồ sơ được phân công. Chỉ tác giả còn quyền viết trên hồ sơ đó được sửa hoặc xóa. Không được đổi tác giả, kể cả owner cũng không được sửa bài của người khác.

## Cách ly dữ liệu

Áp dụng [quy tắc database](database.md) cho từng bảng dự kiến. Bật RLS, cấp GRANT tối thiểu và kiểm tra quyền trên cả hàng cũ lẫn hàng mới. Suy ra gia đình từ hồ sơ hoặc đi ngược chuỗi lần uống → giờ → lịch → thuốc → hồ sơ. Đối chiếu tài khoản đăng nhập với thành viên chưa rời trong đúng gia đình chưa giải tán. Không cấp quyền sức khỏe mặc định cho admin.

FK đơn không tự ngăn tham chiếu chéo. Kiểm tra cả gia đình của người mời, thành viên liên kết, người xác nhận và tác giả so với đối tượng tương ứng. Chặn đổi khóa cha để chuyển dữ liệu sang gia đình khác. Áp dụng cùng phạm vi với ảnh. Kiểm thử hai gia đình, cả khi một tài khoản tham gia cả hai.

## Giới hạn biểu diễn và điểm còn mở

DBML ghi khóa và quan hệ, nhưng không tự thực thi UNIQUE có điều kiện, số hàng con tối thiểu, kiểm tra chéo gia đình, chuyển trạng thái, khóa giao dịch, RLS hay cập nhật thời gian. Các điều kiện trên phải được bảo đảm khi triển khai PostgreSQL và ứng dụng.

Chưa chốt thời hạn lưu dữ liệu, cách xử lý lịch sử khi rời hoặc giải tán, hay yêu cầu lưu dấu vết lần đã hủy. Nếu cần kiểm toán lần hủy, cần xem lại đề xuất loại bỏ hàng đang chờ.
