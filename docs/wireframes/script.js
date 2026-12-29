const paths=['M3 10L12 3L21 10V21H15V14H9V21H3Z','M5 11L11 5A5.66 5.66 0 0 1 19 13L13 19A5.66 5.66 0 0 1 5 11ZM8 8L16 16','M3 6H21V21H3ZM3 10H21M7 3V7M17 3V7M8 15H10M14 15H16','M7 8A5 5 0 1 0 17 8A5 5 0 1 0 7 8M3 22Q4 15 12 15T21 22','M5 3H20V21H5ZM3 8H7M3 16H7M11 9H16M11 14H16','M4 10H8L13 5V19L8 14H4ZM16 9Q19 12 16 15M19 6Q24 12 19 18','M4 12L10 18L21 6','M3 10L12 3L21 10V21H3ZM12 18L8 14Q7 10 12 12Q17 10 16 14Z']
const icon=n=>'<svg aria-hidden="true" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="'+paths[n]+'"/></svg>'
const btn=(n,j,t,d='')=>'<button onclick="go('+j+')"><i>'+icon(n)+'</i><span>'+t+'<small>'+d+'</small></span></button>'
const box=(a,b,c,d='')=>'<div class="box"><div class=row><b>'+a+'</b><span class="tag '+d+'">'+b+'</span></div><p>'+c+'</p></div>'
const titles=['Trang chủ','Lịch uống thuốc','Nhắc uống thuốc','Lịch khám','Nhật ký chăm sóc','Cá nhân']
let overview=true, current=0,taken=false
function go(n){overview=false;current=n;draw()}
function confirmDose(){taken=true;draw()}
function speak(){
 if('speechSynthesis' in window){
 const msg=new SpeechSynthesisUtterance('Bà An ơi, đã đến giờ uống thuốc A. Một viên theo lịch.')
 msg.lang='vi-VN';speechSynthesis.cancel();speechSynthesis.speak(msg)
 }else alert('Trình duyệt chưa hỗ trợ đọc lời nhắc.')
}
function draw(){
 const date=new Date().toLocaleDateString('vi-VN',{weekday:'long',day:'numeric',month:'long'})
 const day='<small style="display:block;margin:5px 0 14px;text-transform:capitalize">'+date+'</small>'
 const head=n=>'<h1>'+titles[n]+'</h1>'+day
 const dose='<button class=hero onclick="go(2)">'+icon(taken?6:1)+'<b>08:00 · Thuốc A</b><p>1 viên · '+(taken?'Đã uống':'Chưa uống')+'</p><em>'+(taken?'Xem xác nhận':'Mở lời nhắc')+' ›</em></button>'
 const pages=[
 '<div class=brand>'+icon(7)+' CareNest</div><h1>Chào bà An!</h1>'+day+dose+'<h2>Lịch khám hôm nay</h2>'+btn(2,3,'14:30 · Tái khám','Phòng khám An Bình')+'<h2>Truy cập nhanh</h2><div class=pair><button onclick="go(1)"><i>'+icon(1)+'</i>Lịch thuốc</button><button onclick="go(4)"><i>'+icon(4)+'</i>Nhật ký</button></div>',
 head(1)+'<h2>Buổi sáng</h2>'+box('06:00','Bỏ lỡ','Thuốc B · 1 viên','bad')+box('07:30','Đã uống','Thuốc C · 1 viên')+dose+'<h2>Buổi tối</h2>'+box('19:00','Chưa uống','Thuốc D · 1 viên','warn'),
 '<div class=center><button class=back onclick="go(1)">‹ Lịch uống thuốc</button><i>'+icon(taken?6:1)+'</i><h1>'+(taken?'Đã ghi nhận':'Đến giờ uống thuốc')+'</h1>'+day+'<div class=box><strong style="font-size:40px">08:00</strong><h2>Thuốc A · 1 viên</h2>'+(taken?'Đã uống lúc 08:15':'Xác nhận trước hoặc lúc 09:00')+'</div>'+(taken?'<button class=green onclick="go(0)">Về trang chủ</button>':'<button onclick="speak()">'+icon(5)+' Nghe lại lời nhắc</button><button class=green onclick="confirmDose()">'+icon(6)+' Đã uống thuốc</button><small>Chỉ nhấn sau khi bà đã uống.</small>')+'</div>',
 head(3)+'<h2>Hôm nay</h2>'+box('14:30','Sắp tới','<b>Tái khám</b><br>Phòng khám An Bình<br>Phòng 102 · Tầng 1','warn')+'<h2>Lịch trước đây</h2>'+box('Hôm qua','Đã khám','Khám mắt · 09:00<br>Phòng khám Minh An')+box('Tuần trước','Đã hủy','Khám định kỳ · 10:30<br>Phòng khám An Bình','bad'),
 head(4)+'<small>Ghi chép của gia đình về bà An</small>'+['Bà đã ăn sáng và đi bộ quanh sân. Chiều nay con sẽ đưa bà đi tái khám.','Bà đọc sách sau bữa tối. Con đã để giấy hẹn khám trong túi xanh.','Bà đi khám mắt về, ăn trưa cùng cả nhà và nghỉ ngơi.'].map((t,k)=>'<div class="box line"><b>'+['Mai','Nam','Mai'][k]+'</b><br><small>'+['Hôm nay · 07:45','Hôm qua · 19:30','Hôm qua · 12:15'][k]+'</small><p>'+t+'</p></div>').join('')+'<button onclick="go(0)">‹ Về trang chủ</button>',
 '<h1>Cá nhân</h1><div class=box><div class=brand><i>'+icon(3)+'</i><b>Nguyễn Thị An</b></div>Gia đình An · Người cao tuổi</div><h2>Thông tin cá nhân</h2><div class=box>Ngày sinh · 12/05/1955<p>Giới tính · Nữ</p><p>Địa chỉ · Hà Nội</p></div><h2>Sức khỏe của bà</h2><div class=box>Nhóm máu · O<p>Dị ứng · Chưa cập nhật</p><p>Bệnh nền · Chưa cập nhật</p></div>'+btn(0,6,'Chuyển gia đình')+'<button style="color:#9d332d" onclick="go(7)">Đăng xuất</button>',
 '<h1>Chọn gia đình</h1>'+btn(7,0,'Gia đình An','Đang sử dụng')+'<p>Bản mẫu có một gia đình.</p>',
 '<h1>Đã đăng xuất</h1><p>Đây là bản mô phỏng.</p>'+btn(7,0,'Mở lại bản mẫu')]
 document.querySelector('main').innerHTML=pages.map((p,n)=>(overview?n<6:n===current)?'<article><aside>08:15<span></span>5G ▰</aside><section>'+p+'</section>'+(n===2||n>5?'':'<nav>'+['Trang chủ','Thuốc','Lịch khám','Cá nhân'].map((t,j)=>{const r=[0,1,3,5][j];return '<button class="'+(r===n?'active':'')+'" onclick="go('+r+')">'+icon(j)+t+'</button>'}).join('')+'</nav>')+'<footer></footer></article>':'').join('')
}
draw()
