import {spawn} from 'node:child_process';

export const OCR_LIMIT=5*1024*1024;
const MAX_OUTPUT=24*1024;
let busy=false;

export async function readReceiptImage(image:Buffer){
 const png=image.subarray(0,8).equals(Buffer.from([137,80,78,71,13,10,26,10]));
 const jpeg=image.subarray(0,3).equals(Buffer.from([255,216,255]));
 if(!png&&!jpeg)throw new Error('Use a JPEG or PNG receipt photo');
 if(busy)throw new Error('Local text scan is busy. Try again or enter the receipt manually.');
 busy=true;
 try{
  return await new Promise<string>((resolve,reject)=>{
   const scan=spawn('tesseract',['stdin','stdout','-l','eng','--psm','6'],{stdio:['pipe','pipe','ignore'],env:{...process.env,OMP_THREAD_LIMIT:'1'}});
   let text='',limit=false;
   const timeout=setTimeout(()=>{limit=true;scan.kill('SIGKILL')},12000);
   scan.stdout.setEncoding('utf8');
   scan.stdout.on('data',(chunk:string)=>{
    text+=chunk;
    if(text.length>MAX_OUTPUT){limit=true;scan.kill('SIGKILL')}
   });
   scan.stdin.on('error',()=>{});
   scan.on('error',()=>{clearTimeout(timeout);reject(new Error('Local OCR is unavailable. Enter the receipt manually.'))});
   scan.on('close',status=>{
    clearTimeout(timeout);
    if(limit||status!==0)reject(new Error('Could not scan this photo. Enter the receipt manually or try a clearer JPEG or PNG.'));
    else resolve(text.trim());
   });
   scan.stdin.end(image);
  });
 }finally{busy=false}
}
