# CareNest · Nhật ký quyết định

Các mốc theo thứ tự thiết kế. Quyết định mới thay thế nội dung cũ trong cùng phạm vi.

| Mốc | Nội dung trước đó | Quyết định áp dụng |
|---|---|---|
| 02.1 · Hồ sơ | Có thể liên kết tài khoản sau | Mỗi thành viên elderly liên kết tối đa một hồ sơ mỗi gia đình. Owner chọn hồ sơ khi mời, liên kết khi nhận. |
| 02.1 · Chuyển quyền | Chưa giới hạn người nhận | Chỉ caregiver đang hoạt động. Owner cũ ở lại trở thành caregiver. |
| 02.1 · Thuốc | Quá 60 phút tính bỏ lỡ | Không xác nhận sớm, chấp nhận đúng mốc +60 phút. Cho phép lịch dài hạn, chống trùng giờ, bảo toàn lịch sử. |
| 02.1 · Khôi phục | Hồ sơ hỗ trợ xóa mềm | Xóa mềm hoặc hủy liên kết dừng nhắc và hủy lần chờ. Khôi phục chỉ áp dụng cho tương lai. |
| 02.2–02.3 · Phân công | 11 bảng, quyền theo vai trò | Thêm bảng thứ 12 cho phân công nhiều–nhiều. Thu hồi mất quyền ghi ngay, kể cả sửa bài cũ. |
| 02.5 · Sức khỏe | Từng cho phép xem chung | Elderly chỉ xem sức khỏe và hồ sơ của mình. |
| 02.5 · Danh sách phân công | Phạm vi xem chưa rõ | Cả ba vai trò xem toàn bộ phân công trong gia đình. |
| 02.5 · Lời mời | Chưa rõ quyền thu hồi | Chỉ owner thu hồi lời mời chưa dùng. Mã và QR cùng mất hiệu lực. |
| 02.5 · Lịch khám | Chưa chốt xóa vật lý | Chỉ hủy bằng trạng thái, cấm xóa vĩnh viễn với mọi vai trò. |

**Đề xuất kỹ thuật** dùng `family_invitations.revoked_at` tùy chọn để phân biệt thu hồi với nhận thành công. Đã ghi trong thiết kế, chưa triển khai database.

**Chưa chốt** quyền sửa lời mời đã phát hành và thời hạn lưu dữ liệu. Xem [quy tắc hiện hành](business-rules.md).
