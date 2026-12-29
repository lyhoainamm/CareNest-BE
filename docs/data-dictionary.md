# Từ điển dữ liệu CareNest

**Supabase Cloud · PostgreSQL · 12 bảng · 90 trường · 19 khóa ngoại**

[ERD và nghiệp vụ](erd.md) · [Mô hình DBML](erd.dbml) · [Quy tắc database](database.md)

## Phạm vi và quy ước

- `auth.users` có sẵn trong Supabase Auth. Mười một bảng thuộc `public` là thiết kế dự kiến. Bảng kỹ thuật `app_metadata` nằm ngoài ERD này.
- **Có** tương ứng NOT NULL, **Không** cho phép NULL. Đây là tính bắt buộc theo thiết kế, kể cả các trường hồ sơ còn ở mức đề xuất. Điều kiện bắt buộc theo ngữ cảnh được ghi dưới mỗi bảng.
- **PK** là khóa chính, **FK** trỏ đến trường đích, **UNIQUE** là duy nhất. Dấu **—** nghĩa là không có khóa đơn. Khóa ghép và khóa có điều kiện được ghi dưới bảng.
- **CHECK** diễn giải điều kiện trên từng hàng theo ERD. DBML chưa khai báo các CHECK này. Quy tắc liên bảng, quyền và giao dịch cần kiểm soát riêng.
- **Mặc định** duy nhất được khai báo là `medication_schedules.time_zone`. Các trường khác chưa có mặc định trong mô hình. Máy chủ ghi hai mốc tạo và cập nhật, không suy diễn cơ chế sinh UUID hay trạng thái ban đầu.

## 1. Tài khoản — `auth.users`

Supabase Auth quản lý danh tính. ERD chỉ mô tả khóa được CareNest tham chiếu.

| Tên trường | Kiểu dữ liệu | Bắt buộc | Khóa | Mô tả |
|---|---|:---:|---|---|
| `id` | `uuid` | Có | PK | Định danh duy nhất của bản ghi. |

Một tài khoản có thể chưa tham gia gia đình nào, tham gia nhiều gia đình và nhận nhiều lời mời.

## 2. Gia đình — `public.families`

Xác định phạm vi dữ liệu chung của các thành viên.

| Tên trường | Kiểu dữ liệu | Bắt buộc | Khóa | Mô tả |
|---|---|:---:|---|---|
| `id` | `uuid` | Có | PK | Định danh duy nhất của bản ghi. |
| `name` | `text` | Có | — | Tên gia đình. |
| `dissolved_at` | `timestamptz` | Không | — | Thời điểm giải tán. Trống nếu chưa giải tán. |
| `created_at` | `timestamptz` | Có | — | Máy chủ ghi thời điểm tạo. |
| `updated_at` | `timestamptz` | Có | — | Máy chủ ghi lúc tạo và mỗi lần cập nhật. |

Mỗi gia đình có ít nhất một hàng thành viên, kể cả lịch sử, và có thể có nhiều hồ sơ, lời mời hoặc chưa có. Giải tán chấm dứt quyền truy cập và hiệu lực lời mời.

## 3. Thành viên — `public.family_members`

Nối tài khoản và gia đình theo quan hệ nhiều–nhiều.

| Tên trường | Kiểu dữ liệu | Bắt buộc | Khóa | Mô tả |
|---|---|:---:|---|---|
| `id` | `uuid` | Có | PK | Định danh duy nhất của bản ghi. |
| `family_id` | `uuid` | Có | FK → `public.families.id` | Gia đình sở hữu bản ghi. |
| `user_id` | `uuid` | Có | FK → `auth.users.id` | Tài khoản tham gia gia đình. |
| `role` | `text` | Có | — | Vai trò trong riêng gia đình này. |
| `left_at` | `timestamptz` | Không | — | Thời điểm rời gia đình. Trống nếu chưa rời. |
| `created_at` | `timestamptz` | Có | — | Máy chủ ghi thời điểm tạo. |
| `updated_at` | `timestamptz` | Có | — | Máy chủ ghi lúc tạo và mỗi lần cập nhật. |

**CHECK** cho `role` gồm `owner` (trưởng gia đình), `caregiver` (người chăm sóc), `elderly` (người cao tuổi). Vai trò có thể khác nhau giữa các gia đình.

**UNIQUE có điều kiện** trên `(family_id, user_id)` khi chưa rời và trên `(family_id)` với owner chưa rời. Giới hạn thứ hai chỉ bảo đảm tối đa một owner. Mỗi gia đình hoạt động phải có đúng một owner, nên tạo cả hai cùng giao dịch. Khóa gia đình khi chuyển quyền, chỉ chuyển cho caregiver đang hoạt động cùng gia đình. Owner cũ trở thành caregiver nếu ở lại hoặc rời trong cùng giao dịch.

## 4. Lời mời — `public.family_invitations`

Ghi nhận quyền tham gia do owner cấp qua mã hoặc QR dùng một lần.

| Tên trường | Kiểu dữ liệu | Bắt buộc | Khóa | Mô tả |
|---|---|:---:|---|---|
| `id` | `uuid` | Có | PK | Định danh duy nhất của bản ghi. |
| `family_id` | `uuid` | Có | FK → `public.families.id` | Gia đình sở hữu bản ghi. |
| `invited_by_member_id` | `uuid` | Có | FK → `public.family_members.id` | Thành viên có quyền trưởng gia đình khi tạo lời mời. |
| `elderly_profile_id` | `uuid` | Không | FK → `public.elderly_profiles.id` | Hồ sơ owner chọn khi mời elderly. |
| `invited_role` | `text` | Có | — | Vai trò do trưởng gia đình chọn. |
| `code_hash` | `text` | Có | UNIQUE | Giá trị băm của mã dùng chung cho nhập tay và QR. |
| `created_at` | `timestamptz` | Có | — | Máy chủ ghi thời điểm tạo. |
| `expires_at` | `timestamptz` | Có | — | Thời điểm hết hạn, đúng 24 giờ sau khi tạo. |
| `revoked_at` | `timestamptz` | Không | — | Đề xuất lưu thời điểm owner thu hồi lời mời chưa dùng. Cả mã và QR mất hiệu lực. |
| `used_at` | `timestamptz` | Không | — | Thời điểm lời mời được sử dụng thành công. |
| `accepted_by_user_id` | `uuid` | Không | FK → `auth.users.id` | Tài khoản đã nhận lời. |
| `updated_at` | `timestamptz` | Có | — | Máy chủ ghi lúc tạo và mỗi lần cập nhật. |

**CHECK** cho `invited_role` chỉ nhận `caregiver` hoặc `elderly`. Hồ sơ bắt buộc với elderly và phải trống với caregiver. Hai trường `used_at` và `accepted_by_user_id` cùng trống hoặc cùng có giá trị. Không cho phép `revoked_at` và `used_at` cùng có giá trị. Hạn dùng đúng 24 giờ.

Owner chọn hồ sơ cùng gia đình, chưa xóa và chưa liên kết. Một hồ sơ có thể được nhắc đến trong nhiều lời mời. Khi nhận, khóa lời mời và hồ sơ liên quan, kiểm tra lại hạn, trạng thái chưa dùng và chưa thu hồi, gia đình, vai trò và liên kết. Tạo thành viên, liên kết elderly và ghi nhận sử dụng trong một giao dịch để tránh nhận trùng.

## 5. Hồ sơ người cao tuổi — `public.elderly_profiles`

Lưu thông tin cá nhân và sức khỏe của một người thuộc đúng một gia đình.

| Tên trường | Kiểu dữ liệu | Bắt buộc | Khóa | Mô tả |
|---|---|:---:|---|---|
| `id` | `uuid` | Có | PK | Định danh duy nhất của bản ghi. |
| `family_id` | `uuid` | Có | FK → `public.families.id` | Gia đình sở hữu bản ghi. |
| `linked_member_id` | `uuid` | Không | FK → `public.family_members.id`, UNIQUE | Thành viên elderly liên kết với hồ sơ, có thể liên kết sau. |
| `full_name` | `text` | Có | — | Họ và tên người cao tuổi. |
| `birth_date` | `date` | Không | — | Ngày sinh. |
| `gender` | `text` | Không | — | Giới tính. |
| `photo_path` | `text` | Không | — | Đường dẫn ảnh trong Supabase Storage. |
| `address` | `text` | Không | — | Địa chỉ. |
| `phone` | `text` | Không | — | Số điện thoại, giữ được số 0 đầu. |
| `blood_type` | `text` | Không | — | Nhóm máu. |
| `underlying_conditions` | `text` | Không | — | Thông tin bệnh nền. |
| `allergies` | `text` | Không | — | Thông tin dị ứng. |
| `health_notes` | `text` | Không | — | Ghi chú sức khỏe. |
| `deleted_at` | `timestamptz` | Không | — | Thời điểm xóa mềm. Bỏ dấu này khi khôi phục. |
| `created_at` | `timestamptz` | Có | — | Máy chủ ghi thời điểm tạo. |
| `updated_at` | `timestamptz` | Có | — | Máy chủ ghi lúc tạo và mỗi lần cập nhật. |

Liên kết hai chiều 0..1 với thành viên elderly cùng gia đình. UNIQUE cho phép nhiều hồ sơ chưa liên kết. Một hồ sơ có thể có nhiều thuốc, lịch khám và nhật ký hoặc chưa có bản ghi nào.

Xóa mềm hoặc hủy liên kết phải dừng nhắc và hủy lần đang chờ. Khôi phục chỉ áp dụng lịch còn hiệu lực cho tương lai, không tạo bù và chỉ theo dõi xác nhận khi có liên kết hợp lệ.

## 6. Thuốc — `public.medications`

Mô tả thuốc của từng hồ sơ.

| Tên trường | Kiểu dữ liệu | Bắt buộc | Khóa | Mô tả |
|---|---|:---:|---|---|
| `id` | `uuid` | Có | PK | Định danh duy nhất của bản ghi. |
| `elderly_profile_id` | `uuid` | Có | FK → `public.elderly_profiles.id` | Hồ sơ người cao tuổi liên quan. |
| `name` | `text` | Có | — | Tên thuốc. |
| `dosage` | `text` | Có | — | Liều dùng dạng văn bản. |
| `created_at` | `timestamptz` | Có | — | Máy chủ ghi thời điểm tạo. |
| `updated_at` | `timestamptz` | Có | — | Máy chủ ghi lúc tạo và mỗi lần cập nhật. |

Mỗi thuốc thuộc một hồ sơ và có thể có từ 0 đến nhiều lịch. Việc chống trùng thời điểm xét trên cùng thuốc.

## 7. Lịch thuốc — `public.medication_schedules`

Xác định quy tắc lặp và khoảng ngày áp dụng cho một thuốc.

| Tên trường | Kiểu dữ liệu | Bắt buộc | Khóa | Mô tả |
|---|---|:---:|---|---|
| `id` | `uuid` | Có | PK | Định danh duy nhất của bản ghi. |
| `medication_id` | `uuid` | Có | FK → `public.medications.id` | Thuốc áp dụng lịch này. |
| `weekdays` | `smallint[]` | Có | — | Các thứ lặp lại trong tuần. |
| `start_date` | `date` | Có | — | Ngày bắt đầu, tính cả ngày này. |
| `end_date` | `date` | Không | — | Ngày cuối cùng, để trống với thuốc dài hạn. |
| `time_zone` | `text` | Có | — | Múi giờ diễn giải ngày và giờ uống. Mặc định `Asia/Ho_Chi_Minh`. |
| `retired_at` | `timestamptz` | Không | — | Mốc ngừng áp dụng phiên bản lịch cũ, không bao gồm chính mốc này. |
| `created_at` | `timestamptz` | Có | — | Máy chủ ghi thời điểm tạo. |
| `updated_at` | `timestamptz` | Có | — | Máy chủ ghi lúc tạo và mỗi lần cập nhật. |

**CHECK** khi có ngày kết thúc, ngày đó không trước ngày bắt đầu. ERD đề xuất `weekdays` không rỗng, không lặp, dùng thứ ISO từ 1 (thứ Hai) đến 7 (Chủ nhật).

Mỗi lịch có ít nhất một giờ. Khi sửa, kết thúc phiên bản cũ tại `retired_at`, tạo lịch và khung giờ mới từ mốc đó. Giữ khóa, khung giờ và lịch sử cũ. Chỉ lập lại các lần tương lai bị ảnh hưởng.

## 8. Khung giờ uống — `public.medication_schedule_times`

Biểu diễn từng giờ uống trong một lịch.

| Tên trường | Kiểu dữ liệu | Bắt buộc | Khóa | Mô tả |
|---|---|:---:|---|---|
| `id` | `uuid` | Có | PK | Định danh duy nhất của bản ghi. |
| `schedule_id` | `uuid` | Có | FK → `public.medication_schedules.id` | Lịch chứa khung giờ. |
| `dose_time` | `time` | Có | — | Giờ uống địa phương theo múi giờ của lịch. |
| `created_at` | `timestamptz` | Có | — | Máy chủ ghi thời điểm tạo. |
| `updated_at` | `timestamptz` | Có | — | Máy chủ ghi lúc tạo và mỗi lần cập nhật. |

**UNIQUE** `(schedule_id, dose_time)`. Khi lưu, khóa theo thuốc và xét mọi lịch giao nhau, kể cả lịch dài hạn. So sánh ngày, thứ và giờ sau quy đổi múi giờ để chặn trùng thời điểm thực tế, ngay cả khi chưa theo dõi xác nhận.

## 9. Lần uống thuốc — `public.medication_logs`

Ghi nhận từng lần phát sinh từ một khung giờ. Khung giờ có thể chưa có lần uống nào.

| Tên trường | Kiểu dữ liệu | Bắt buộc | Khóa | Mô tả |
|---|---|:---:|---|---|
| `id` | `uuid` | Có | PK | Định danh duy nhất của bản ghi. |
| `schedule_time_id` | `uuid` | Có | FK → `public.medication_schedule_times.id` | Khung giờ gốc của lần uống. |
| `scheduled_at` | `timestamptz` | Có | — | Thời điểm uống dự kiến. |
| `status` | `text` | Có | — | Trạng thái lần uống. |
| `taken_at` | `timestamptz` | Không | — | Thời điểm máy chủ ghi nhận xác nhận. |
| `confirmed_by_member_id` | `uuid` | Không | FK → `public.family_members.id` | Thành viên elderly đã xác nhận uống thuốc. |
| `created_at` | `timestamptz` | Có | — | Máy chủ ghi thời điểm tạo. |
| `updated_at` | `timestamptz` | Có | — | Máy chủ ghi lúc tạo và mỗi lần cập nhật. |

**UNIQUE** `(schedule_time_id, scheduled_at)`. Khi sinh lần uống, kiểm tra thêm trùng thời điểm giữa các lịch cùng thuốc trong giao dịch khóa thuốc.

**CHECK** cho `status` gồm `pending` (chờ), `taken` (đã uống), `missed` (bỏ lỡ). Chỉ `taken` có đủ người và thời điểm xác nhận. Hai trường này phải trống với các trạng thái khác.

Chỉ elderly liên kết đúng hồ sơ được xác nhận, từ giờ dự kiến đến đúng 60 phút sau, gồm cả hai mốc theo giờ máy chủ. Chỉ chuyển từ `pending` một lần, nguyên tử. Quá hạn chưa xác nhận thì chuyển `missed` kể cả khi tác vụ nền chậm. Không theo dõi hoặc tính bỏ lỡ khi chưa liên kết tài khoản.

**Đề xuất hủy** khi xóa mềm hoặc hủy liên kết là khóa hồ sơ, xử lý các lần đã quá hạn rồi loại bỏ riêng hàng còn `pending` trong giao dịch. Giữ lịch sử `taken`, `missed` và người xác nhận. Hủy thông báo đã lên lịch và kiểm tra lại trước khi gửi. Không thêm trạng thái thứ tư.

## 10. Lịch khám — `public.appointments`

Ghi thời gian, địa điểm và nội dung từng cuộc hẹn của một hồ sơ.

| Tên trường | Kiểu dữ liệu | Bắt buộc | Khóa | Mô tả |
|---|---|:---:|---|---|
| `id` | `uuid` | Có | PK | Định danh duy nhất của bản ghi. |
| `elderly_profile_id` | `uuid` | Có | FK → `public.elderly_profiles.id` | Hồ sơ người cao tuổi liên quan. |
| `scheduled_at` | `timestamptz` | Có | — | Thời điểm khám. |
| `location` | `text` | Có | — | Địa điểm khám. |
| `content` | `text` | Có | — | Nội dung khám. |
| `status` | `text` | Có | — | Trạng thái cuộc hẹn. |
| `created_at` | `timestamptz` | Có | — | Máy chủ ghi thời điểm tạo. |
| `updated_at` | `timestamptz` | Có | — | Máy chủ ghi lúc tạo và mỗi lần cập nhật. |

**CHECK** cho `status` gồm `upcoming` (sắp tới), `completed` (đã hoàn thành), `cancelled` (đã hủy).

## 11. Nhật ký chăm sóc — `public.care_journals`

Gắn từng ghi chép văn bản với một hồ sơ và một tác giả.

| Tên trường | Kiểu dữ liệu | Bắt buộc | Khóa | Mô tả |
|---|---|:---:|---|---|
| `id` | `uuid` | Có | PK | Định danh duy nhất của bản ghi. |
| `elderly_profile_id` | `uuid` | Có | FK → `public.elderly_profiles.id` | Hồ sơ người cao tuổi liên quan. |
| `author_member_id` | `uuid` | Có | FK → `public.family_members.id` | Tác giả xác định từ phiên đăng nhập, không được đổi. |
| `content` | `text` | Có | — | Nội dung nhật ký dạng văn bản. |
| `created_at` | `timestamptz` | Có | — | Máy chủ ghi thời điểm tạo. |
| `updated_at` | `timestamptz` | Có | — | Máy chủ ghi lúc tạo và mỗi lần cập nhật. |

**CHECK** nội dung không rỗng. Một thành viên có thể viết nhiều bài. Owner được viết cho hồ sơ trong gia đình. Caregiver chỉ được viết cho hồ sơ được phân công. Chỉ tác giả còn quyền viết trên hồ sơ đó được sửa hoặc xóa. Không được đổi tác giả, kể cả owner cũng không được sửa bài của người khác.

## 12. Phân công chăm sóc — `public.care_assignments`

Một caregiver có thể chăm sóc nhiều hồ sơ và một hồ sơ có thể có nhiều caregiver. Mỗi bên có thể chưa có phân công. Mỗi hàng xác định đúng một người nhận, một hồ sơ và một người giao.

| Tên trường | Kiểu dữ liệu | Bắt buộc | Khóa | Mô tả |
|---|---|:---:|---|---|
| `id` | `uuid` | Có | PK | Định danh lần phân công. |
| `caregiver_member_id` | `uuid` | Có | FK → `public.family_members.id` | Thành viên nhận chăm sóc. |
| `elderly_profile_id` | `uuid` | Có | FK → `public.elderly_profiles.id` | Hồ sơ được chăm sóc. |
| `assigned_by_member_id` | `uuid` | Có | FK → `public.family_members.id` | Owner thực hiện phân công tại thời điểm giao. |
| `assigned_at` | `timestamptz` | Có | — | Thời điểm bắt đầu phân công. |
| `revoked_at` | `timestamptz` | Không | — | Thời điểm thu hồi, trống khi chưa thu hồi. |
| `created_at` | `timestamptz` | Có | — | Máy chủ ghi thời điểm tạo. |
| `updated_at` | `timestamptz` | Có | — | Máy chủ ghi lúc tạo và mỗi lần cập nhật. |

**UNIQUE có điều kiện** trên `(caregiver_member_id, elderly_profile_id)` khi `revoked_at` trống. Mỗi lần phân công lại tạo hàng mới. **CHECK** thời điểm thu hồi nếu có không trước thời điểm phân công.

Chỉ owner đang hoạt động được phân công hoặc thu hồi. Khi tạo, đối chiếu người phân công với phiên đăng nhập, kiểm tra người nhận là caregiver đang hoạt động và cả hai thành viên thuộc gia đình của hồ sơ. Không suy ra quyền từ người phân công trong quá khứ. Khi thu hồi, quyền quản lý theo phân công mất ngay, quyền xem của thành viên còn hoạt động vẫn giữ nguyên. Xem [ma trận quyền](permissions.md).

## Cách ly dữ liệu và giới hạn

Bật RLS trên các bảng dự kiến, chỉ cấp quyền cần thiết. Kiểm tra hàng cũ và mới theo tài khoản, vai trò và tư cách thành viên chưa rời trong gia đình chưa giải tán. Với lần uống, lần theo khung giờ → lịch → thuốc → hồ sơ → gia đình.

Đối chiếu cùng gia đình cho người mời, hồ sơ được mời, thành viên liên kết, người xác nhận và tác giả. Chặn đổi khóa cha để chuyển dữ liệu sang gia đình khác. Áp dụng cùng phạm vi cho ảnh. Admin không mặc định được đọc dữ liệu sức khỏe. Kiểm thử cả trường hợp một tài khoản tham gia hai gia đình.

**Chưa chốt** thời hạn lưu dữ liệu, cách xử lý lịch sử khi rời hoặc giải tán gia đình và yêu cầu lưu dấu vết lần uống đã hủy.
