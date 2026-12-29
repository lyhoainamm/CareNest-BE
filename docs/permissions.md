# CareNest — Phân quyền theo gia đình

[ERD](erd.md) · [Từ điển dữ liệu](data-dictionary.md) · [Nguyên tắc database](database.md)

## Cách đọc

Mỗi yêu cầu được xét trong **gia đình của dữ liệu** theo tư cách thành viên hiện tại của tài khoản. Không cộng quyền giữa các gia đình. Các cột lần lượt tương ứng với `owner`, `caregiver` và `elderly`.

- **Có** áp dụng trong gia đình đang hoạt động và vẫn phải thỏa điều kiện của dòng. **Không** là không cấp quyền trực tiếp.
- **Được giao** đòi hỏi phân công chưa thu hồi cho đúng thành viên và hồ sơ. **Cá nhân** chỉ hồ sơ liên kết với chính thành viên elderly, không dựa vào tên hay email.
- **Cần chốt** là phạm vi chưa đủ rõ để cấp quyền rộng. Tạm giới hạn theo nguyên tắc quyền tối thiểu.

## Gia đình, thành viên và lời mời

| Chức năng | Trưởng gia đình | Người chăm sóc | Người cao tuổi | Điều kiện |
|---|---|---|---|---|
| Xem thông tin gia đình và thành viên | Có | Có | Có | Chỉ danh sách trong gia đình, không mở quyền đọc toàn bộ tài khoản Auth. |
| Tạo gia đình | Theo tài khoản | Theo tài khoản | Theo tài khoản | Vai trò ở gia đình cũ không quyết định quyền tạo mới. Tạo cùng một owner. |
| Sửa thông tin gia đình | Có | Không | Không | Đúng gia đình. |
| Giải tán gia đình | Có | Không | Không | Chấm dứt quyền truy cập và hiệu lực lời mời. Không suy ra xóa vật lý. |
| Xem lời mời, mã và QR | Có | Không | Không | Không tiết lộ giá trị băm hoặc bí mật đã phát hành. |
| Tạo lời mời | Có | Không | Không | Chọn caregiver hoặc elderly. Chỉ mời elderly phải chọn hồ sơ hợp lệ. |
| Sửa lời mời đã phát hành | Cần chốt | Không | Không | ERD chưa quy định sửa sau khi phát mã. |
| Thu hồi mã mời và QR | Có | Không | Không | Chỉ khi chưa dùng. Thu hồi một lần vô hiệu cả mã và QR. |
| Thêm thành viên qua lời mời | Tạo lời mời | Không | Không | Người được mời tự nhận bằng mã hoặc QR trong 24 giờ, dùng một lần nếu chưa thu hồi. Liên kết hồ sơ elderly trong cùng giao dịch. |
| Đổi vai trò | Có | Không | Không | Không tạo thêm owner. Kiểm tra lại phân công và liên kết theo vai trò mới. |
| Loại thành viên | Có | Không | Không | Ngừng quyền ngay. Không để gia đình hoạt động thiếu owner. |
| Tự rời gia đình | Sau chuyển quyền | Có | Có | Kiểm tra lại tư cách thành viên ngay khi rời. |
| Chuyển quyền | Có | Không | Không | Chỉ cho caregiver đang hoạt động cùng gia đình. Owner cũ ở lại trở thành caregiver. |

## Hồ sơ và phân công

| Chức năng | Trưởng gia đình | Người chăm sóc | Người cao tuổi | Điều kiện |
|---|---|---|---|---|
| Xem thông tin sức khỏe | Có | Có | Cá nhân | Không đọc sức khỏe người khác kể cả cùng gia đình. |
| Xem hồ sơ đầy đủ | Có | Có | Cá nhân | Caregiver không cần phân công để xem. |
| Thêm hồ sơ | Có | Không | Không | Hồ sơ thuộc đúng một gia đình. |
| Sửa hồ sơ | Có | Không | Không | Không chuyển hồ sơ sang gia đình khác. |
| Xóa mềm hồ sơ | Có | Không | Không | Dừng nhắc, hủy lần chờ, giữ lịch sử đã hoàn thành. |
| Khôi phục hồ sơ | Có | Không | Không | Chỉ tiếp tục lịch còn hiệu lực trong tương lai. |
| Xóa vĩnh viễn hồ sơ | Không | Không | Không | Chưa có quy tắc xóa vật lý. |
| Xem phân công | Có | Có | Có | Toàn gia đình, không mở thêm quyền đọc hồ sơ. |
| Thêm phân công | Có | Không | Không | Caregiver đang hoạt động, cùng gia đình với owner và hồ sơ. Không trùng cặp còn hiệu lực. |
| Sửa người nhận hoặc hồ sơ | Thu hồi rồi giao lại | Không | Không | Giữ lịch sử người giao và thời điểm. |
| Thu hồi phân công | Có | Không | Không | Mất quyền quản lý ngay trên hồ sơ đó. |
| Xóa lịch sử phân công | Không | Không | Không | Thu hồi bằng thời điểm, không xóa hàng. |

## Thuốc, lịch khám và nhật ký

| Chức năng | Trưởng gia đình | Người chăm sóc | Người cao tuổi | Điều kiện |
|---|---|---|---|---|
| Xem thuốc, lịch và lần uống | Có | Có | Cá nhân | Xác định hồ sơ qua chuỗi khóa ngoại. |
| Thêm thuốc | Có | Được giao | Không | Đúng hồ sơ. |
| Sửa thuốc | Có | Được giao | Không | Không chuyển sang hồ sơ khác để vượt quyền. |
| Xóa thuốc | Có | Được giao | Không | Bảo toàn lịch sử uống. |
| Thêm lịch hoặc giờ uống | Có | Được giao | Không | Không trùng thời điểm của cùng thuốc. |
| Sửa lịch hoặc giờ uống | Có | Được giao | Không | Tạo phiên bản mới, không sửa lịch sử. |
| Xóa lịch hoặc giờ uống | Có | Được giao | Không | Ngừng hiệu lực, giữ dữ liệu quá khứ. |
| Tạo lần uống | Không | Không | Không | Hệ thống tạo khi có liên kết hợp lệ. |
| Xác nhận đã uống | Không | Không | Cá nhân | Chỉ từ pending, từ giờ dự kiến đến đúng 60 phút sau theo giờ máy chủ. Không xác nhận thay. |
| Sửa hoặc xóa lần uống trực tiếp | Không | Không | Không | Hệ thống xử lý quá hạn và hủy theo ERD. |
| Xem lịch khám | Có | Có | Cá nhân | Chỉ lịch của hồ sơ được phép xem. |
| Thêm lịch khám | Có | Được giao | Không | Kiểm tra hồ sơ đích. |
| Sửa lịch khám | Có | Được giao | Không | Bao gồm đánh dấu hoàn thành. |
| Hủy lịch khám | Có | Được giao | Không | Chuyển sang `cancelled`. |
| Xóa vĩnh viễn lịch khám | Không | Không | Không | Giữ lịch sử. |
| Xem nhật ký | Có | Có | Cá nhân | Elderly xem bài viết về hồ sơ mình, không phải bài do mình viết. |
| Thêm nhật ký | Có | Được giao | Không | Chỉ văn bản. Máy chủ xác định tác giả. |
| Sửa nhật ký | Tác giả | Tác giả và được giao | Không | Không đổi tác giả hoặc hồ sơ. |
| Xóa nhật ký | Tác giả | Tác giả và được giao | Không | Owner không được xóa bài của người khác. |

## RLS và kiểm tra toàn vẹn

1. Bật RLS và cấp quyền tối thiểu cho từng bảng dự kiến. Vai trò gia đình lấy từ thành viên đang hoạt động, không lấy từ dữ liệu client gửi. Không mặc định cho admin đọc sức khỏe. Không áp chính sách công khai của metadata cho dữ liệu gia đình.
2. Kiểm tra phạm vi đọc riêng với quyền ghi. Đối chiếu cả hàng hiện tại và hàng sau thay đổi. Với lần uống, lần theo giờ → lịch → thuốc → hồ sơ → gia đình. Áp dụng cùng nguyên tắc cho Storage và Edge Functions.
3. Kiểm tra quyền trên máy chủ ở mỗi thao tác. Khi ghi, phối hợp khóa giao dịch với thu hồi để yêu cầu ghi sau thu hồi không dùng quyền cũ. Không chỉ dựa vào JWT hoặc bộ nhớ đệm. Không cho sửa các khóa cha để đổi phạm vi.
4. Nếu người nhận rời, bị loại hoặc mất vai trò caregiver, phân công cũ không đủ để cấp quyền. Không để đường ghi trực tiếp bỏ qua kiểm tra owner, tác giả hoặc người xác nhận.

5. Mã và QR trỏ tới cùng lời mời. Khóa cùng bản ghi khi nhận hoặc thu hồi, kiểm tra lại quyền và trạng thái trước khi ghi. Từ chối nhận nếu đã dùng, hết hạn hoặc đã thu hồi. Chỉ owner được ghi thời điểm thu hồi.

## Tình huống nghiệm thu dự kiến

Chuẩn bị hai gia đình A và B, hai hồ sơ P và Q ở A, caregiver C chỉ được giao P. Kiểm thử cả qua API trực tiếp và giao diện.

| Tình huống | Kết quả mong đợi |
|---|---|
| C là owner ở B | Không thể dùng quyền B để sửa hồ sơ hoặc phân công ở A. |
| Owner giao P hai lần đồng thời, giao cho người ở B hoặc người đã rời | Chỉ một phân công hợp lệ được tạo. Từ chối mọi tham chiếu sai gia đình hoặc vai trò. |
| C xem P và Q, thêm thuốc, sửa lịch khám và viết nhật ký | Xem cả hai, chỉ ghi trên P. Không sửa được hồ sơ P. |
| Thu hồi P trong lúc C đang mở biểu mẫu | Yêu cầu lưu mới bị từ chối, kể cả sửa bài cũ của C. C vẫn xem được. |
| Owner sửa bài của C, C xóa bài của owner | Cả hai bị từ chối. |
| Elderly liên kết P đọc lịch và nhật ký Q hoặc sửa P | Từ chối. Chỉ đọc lịch và nhật ký P. |
| Xác nhận sớm, đúng giờ, đúng phút 60, muộn hoặc gửi trùng | Chỉ chính elderly được xác nhận một lần trong cửa sổ hợp lệ. Thử từng mốc trên lần uống riêng. |
| Hai tài khoản dùng cùng mã và QR, hoặc dùng mã đã hết hạn | Tối đa một lần nhận hợp lệ, không liên kết chéo hoặc nhận sau hạn. |
| Chuyển quyền cho caregiver rồi owner cũ ở lại | Đúng một owner mới. Owner cũ là caregiver, không tự có quyền ghi trên mọi hồ sơ. |
| Rời hoặc giải tán rồi truy cập bằng phiên cũ | Không đọc hoặc ghi dữ liệu gia đình đã mất quyền. |

### Kiểm tra bổ sung cho bốn quyết định mới

- Liên kết hai elderly khác nhau với P và Q. Mỗi người đọc được sức khỏe mình, cả hai yêu cầu đọc chéo đều bị từ chối.
- Cả ba vai trò ở A đọc được phân công P và Q. Người chỉ thuộc B không đọc được.
- Caregiver và elderly không thu hồi được lời mời. Owner thu hồi mã chưa dùng thì cả mã lẫn QR bị từ chối. Mã đã dùng không thể thu hồi.
- Thử xóa vĩnh viễn lịch khám bằng cả ba vai trò, kể cả caregiver được giao. Mọi yêu cầu đều thất bại. Owner và caregiver được giao vẫn hủy được lịch.
