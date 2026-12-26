import fs from 'node:fs/promises';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {createHash,randomBytes,createCipheriv} from 'node:crypto';
import {execFileSync} from 'node:child_process';
const base=path.join(path.dirname(fileURLToPath(import.meta.url)),'.fixtures');
await fs.mkdir(base,{recursive:true});
await setupQuality();
if (process.argv.includes('--quality-only')) process.exit(0);
const response=await fetch('https://flutter.github.io/assets-for-api-docs/assets/videos/bee.mp4');
if(!response.ok)throw new Error('Test video HTTP '+response.status);
const data=Buffer.from(await response.arrayBuffer());
if(createHash('sha256').update(data).digest('hex')!=='91d703354b3bb77b42dc49152f82548668e981525c89464654cb4ca9f802fffc')throw new Error('Test video checksum changed; review the upstream media before updating the fixture.');
const video=path.join(base,'bee.mp4');await fs.writeFile(video,data);
execFileSync('ffmpeg',['-y','-hide_banner','-loglevel','error','-stream_loop','14','-i',video,'-c','copy','-movflags','+faststart',path.join(base,'social-long.mp4')],{stdio:'inherit'});
const plain=path.join(base,'hls'),encrypted=path.join(base,'hls-aes');
await fs.mkdir(plain,{recursive:true});await fs.mkdir(encrypted,{recursive:true});
execFileSync('ffmpeg',['-y','-hide_banner','-loglevel','error','-i',video,'-c','copy','-hls_time','2','-hls_playlist_type','vod','-hls_segment_filename',path.join(plain,'segment%d.ts'),path.join(plain,'index.m3u8')],{stdio:'inherit'});
const playlist=await fs.readFile(path.join(plain,'index.m3u8'),'utf8');
const segments=playlist.split(/\r?\n/).filter(l=>l&&!l.startsWith('#'));const key=randomBytes(16);await fs.writeFile(path.join(encrypted,'key.bin'),key);
for(const [i,name]of segments.entries()){const iv=Buffer.alloc(16);iv.writeUInt32BE(i+7,12);const cipher=createCipheriv('aes-128-cbc',key,iv);const clear=await fs.readFile(path.join(plain,name));await fs.writeFile(path.join(encrypted,name),Buffer.concat([cipher.update(clear),cipher.final()]));}
await fs.writeFile(path.join(encrypted,'index.m3u8'),playlist.replace('#EXTM3U','#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="key.bin"').replace('#EXT-X-MEDIA-SEQUENCE:0','#EXT-X-MEDIA-SEQUENCE:7'));
console.log('Fixtures ready: MP4, HLS, AES-128 HLS.');

async function setupQuality() {
  const root = path.join(base, 'video-quality');
  await fs.mkdir(root, { recursive: true });
  function encode(...args) {
    execFileSync('ffmpeg', ['-y', '-hide_banner', '-loglevel', 'error', ...args],
      { cwd: root, stdio: 'inherit' });
  }
  const hls = ['-hls_time', '4', '-hls_playlist_type', 'vod'];
  const variants = [[1920,1080,5800000],[1280,720,2400000],[854,480,900000]];
  const masters = { master: [], bandwidth: [], duplicate: [], audio: [] };
  for (const [w,h,b] of variants) {
    await fs.mkdir(path.join(root, String(h)), { recursive: true });
    // Repeat a short deterministic chart to allow two-minute stability runs.
    encode('-f','lavfi','-i',`testsrc=size=${w}x${h}:rate=24:duration=8`,
      '-vf',`drawtext=text=Qingying-${h}p:fontsize=16:x=30:y=30:fontcolor=white,drawgrid=w=64:h=64:t=1:c=white@0.3,rotate=0.03`,
      '-pix_fmt','yuv420p','-c:v','libx264','-preset','veryfast','-g','96','-sc_threshold','0',`${h}.mp4`);
    encode('-stream_loop','15','-i',`${h}.mp4`,'-c','copy',...hls,`${h}/index.m3u8`);
    const stream = '#EXT-X-STREAM-INF:BANDWIDTH=' + b;
    const info = stream + `,RESOLUTION=${w}x${h}`;
    const uri = `\n${h}/index.m3u8`;
    masters.master.push(info + uri);
    masters.bandwidth.push(stream + uri);
    masters.duplicate.push(info + uri);
    masters.audio.push(info + ',AUDIO="tone"' + uri);
  }
  encode('-stream_loop','15','-i','480.mp4','-c','copy','-movflags','+faststart','chart.mp4');
  encode('-f','lavfi','-i','sine=frequency=440:duration=128','-c:a','aac',...hls,'tone.m3u8');
  masters.audio.unshift('#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="tone",NAME="Tone",DEFAULT=YES,AUTOSELECT=YES,URI="tone.m3u8"');
  masters.duplicate.push('#EXT-X-STREAM-INF:BANDWIDTH=1200000,RESOLUTION=1280x720\n720/index.m3u8?low');
  masters.single = masters.master.slice(0,1);
  masters.ads = masters.master.map(line => line.replace('720/index','720/marked'));
  const child = await fs.readFile(path.join(root,'720','index.m3u8'),'utf8');
  await fs.writeFile(path.join(root,'720','marked.m3u8'),child.replace(
    /(#EXTINF:[^\n]+\nindex2\.ts\n)/, '#EXT-X-CUE-OUT:4\n$1#EXT-X-CUE-IN\n'));
  for (const fault of ['403','html','404','slow']) {
    masters[fault] = masters.master.map(line => line.replace('720/index',fault + '/index'));
  }
  for (const [name, lines] of Object.entries(masters)) {
    await fs.writeFile(path.join(root,name+'.m3u8'), ['#EXTM3U',...lines,''].join('\n'));
  }
  console.log('Video quality fixtures ready.');
}
