import { Innertube, UniversalCache } from 'youtubei.js';
import path from 'path';
import fs from 'fs';
import { execSync } from 'child_process';

const cacheDir = path.join(__dirname, '.cache');
const cache = new UniversalCache(true, cacheDir);
const codeFilePath = path.join(__dirname, 'auth_info.json');
const credPath = path.join(__dirname, 'oauth_credentials.json');

console.log('🔄 Đang khởi tạo phiên xác thực YouTube OAuth...');
const yt = await Innertube.create({ cache });

yt.session.on('auth-pending', (data) => {
  console.log('\n======================================================');
  console.log('🔑 XÁC THỰC TÀI KHOẢN GOOGLE / YOUTUBE CHO SERVER:');
  console.log(`👉 1. Mở liên kết: \x1b[36m${data.verification_url}\x1b[0m`);
  console.log(`👉 2. Nhập mã code: \x1b[32m\x1b[1m${data.user_code}\x1b[0m`);
  console.log('======================================================');
  console.log('⏳ Đang chờ xác nhận từ trình duyệt của bạn...\n');
  fs.writeFileSync(codeFilePath, JSON.stringify({
    url: data.verification_url,
    code: data.user_code,
    expires_in: data.expires_in,
    interval: data.interval,
    createdAt: Date.now()
  }, null, 2), 'utf-8');
});

yt.session.on('auth', async ({ credentials }) => {
  console.log('🎉 XÁC THỰC THÀNH CÔNG!');
  console.log('Đang ghi token vào:', credPath);
  fs.writeFileSync(credPath, JSON.stringify(credentials, null, 2), 'utf-8');
  await yt.session.oauth.cacheCredentials().catch(() => {});
  try {
    fs.unlinkSync(codeFilePath);
  } catch {}
  try {
    execSync('pm2 restart ktube', { stdio: 'inherit' });
    console.log('🚀 Đã tự động restart KTube trên PM2!');
  } catch (e: any) {
    console.error('Lỗi restart PM2:', e.message);
  }
  process.exit(0);
});

yt.session.on('auth-error', (err) => {
  console.error('❌ Lỗi xác thực:', err);
  process.exit(1);
});

await yt.session.signIn();
