# CareNest · Quy tắc nghiệp vụ

## Gia đình và thành viên

Một tài khoản có thể tham gia nhiều gia đình. Mỗi gia đình đang hoạt động có đúng một trưởng gia đình. Chỉ trưởng gia đình quản lý thành viên, đổi vai trò, phân công và giải tán. Trước khi rời một gia đình vẫn hoạt động, trưởng gia đình phải chuyển quyền cho người chăm sóc đang hoạt động. Nếu ở lại, người chuyển quyền trở thành người chăm sóc.

Trưởng gia đình chọn vai trò khi mời. Mã và QR dùng chung một lời mời, dùng một lần trong 24 giờ. Chỉ trưởng gia đình được thu hồi khi chưa dùng. Nhận và thu hồi đồng thời chỉ được thành công một thao tác. Giải tán làm mất quyền truy cập và vô hiệu lời mời. Thành viên rời hoặc bị loại mất quyền ngay.

## Hồ sơ và chăm sóc

- Một gia đình có nhiều hồ sơ. Mỗi hồ sơ thuộc đúng một gia đình và có thể chưa liên kết tài khoản. Khi mời người cao tuổi, chọn hồ sơ chưa xóa và chưa liên kết trong gia đình. Nhận lời hợp lệ tự động liên kết. Mỗi bên có tối đa một liên kết trong gia đình.
- Chỉ trưởng gia đình tạo, sửa, xóa mềm và khôi phục hồ sơ. Trưởng gia đình và người chăm sóc xem dữ liệu chăm sóc trong gia đình. Người cao tuổi chỉ xem dữ liệu sức khỏe, hồ sơ, lịch và nhật ký của mình.
- Cả ba vai trò xem thành viên và phân công. Một người chăm sóc có thể nhận nhiều hồ sơ và ngược lại. Chỉ giao cho người chăm sóc đang hoạt động cùng gia đình. Không tạo hai phân công đồng thời cho cùng cặp.
- Trưởng gia đình quản lý thuốc và lịch khám, viết nhật ký cho mọi hồ sơ. Người chăm sóc chỉ thực hiện các thao tác này khi còn được giao. Thu hồi có hiệu lực ngay, vẫn được xem.

## Thuốc và nhắc uống

Mỗi thuốc thuộc một hồ sơ. Lịch có ngày bắt đầu, ngày kết thúc tùy chọn, ngày trong tuần và một hoặc nhiều giờ. Múi giờ mặc định là `Asia/Ho_Chi_Minh`. Các lịch cùng thuốc không được trùng thời điểm thực tế. Sửa lịch giữ nguyên lịch sử.

Chưa liên kết tài khoản thì không theo dõi xác nhận. Chỉ người cao tuổi tự xác nhận một lần từ giờ dự kiến đến hết phút thứ 60 (kể cả đúng mốc +60 phút theo giờ máy chủ). Lần đang chờ (`pending`) chuyển thành `taken` khi xác nhận hợp lệ hoặc `missed` khi quá hạn.

Xóa mềm hoặc hủy liên kết dừng nhắc và hủy lần còn chờ, không tính bỏ lỡ và không thêm trạng thái. Giữ lịch sử đã hoàn tất. Khi khôi phục, chỉ tiếp tục lịch còn hiệu lực trong tương lai.

## Lịch khám và nhật ký

Lịch khám ghi thời gian, địa điểm và nội dung. Các trạng thái gồm sắp tới (`upcoming`), hoàn thành (`completed`) và đã hủy (`cancelled`). Không xóa vĩnh viễn.

Nhật ký chỉ gồm văn bản. Chỉ tác giả được sửa hoặc xóa bài của mình. Người chăm sóc phải còn phân công kể cả với bài cũ.

Xem [ma trận quyền và tình huống nghiệm thu](permissions.md) để kiểm tra từng thao tác.
