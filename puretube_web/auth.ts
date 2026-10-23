import { Innertube, UniversalCache } from 'youtubei.js';
import path from 'path';

const cacheDir = path.join(__dirname, '.cache');
const cache = new UniversalCache(true, cacheDir);

console.log('🔄 Đang khởi tạo phiên xác thực YouTube OAuth...');
const yt = await Innertube.create({ cache });

yt.session.on('auth-pending', (data) => {
  console.log('\n======================================================');
  console.log('🔑 XÁC THỰC TÀI KHOẢN GOOGLE / YOUTUBE CHO SERVER:');
  console.log(`👉 1. Mở liên kết: \x1b[36m${data.verification_url}\x1b[0m`);
  console.log(`👉 2. Nhập mã code: \x1b[32m\x1b[1m${data.user_code}\x1b[0m`);
  console.log('======================================================');
  console.log('⏳ Đang chờ xác nhận từ trình duyệt của bạn...\n');
});

yt.session.on('auth', ({ credentials }) => {
  console.log('🎉 XÁC THỰC THÀNH CÔNG!');
  console.log(`Token đã được lưu an toàn tại: ${cacheDir}`);
  console.log('Server KTube giờ đây có thể phát video không bị chặn bot.');
  process.exit(0);
});

yt.session.on('auth-error', (err) => {
  console.error('❌ Lỗi xác thực:', err);
  process.exit(1);
});

await yt.session.signIn();
