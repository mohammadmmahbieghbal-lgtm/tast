import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import webpush from "npm:web-push@3.6.7";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Content-Type": "application/json"
};
const reply = (body: unknown, status=200) => new Response(JSON.stringify(body), {status,headers:cors});
const allowedEvents = new Set(["result","leader","season","fixture"]);

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok",{headers:cors});
  if (req.method !== "POST") return reply({error:"Method not allowed"},405);
  try {
    const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
    const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const VAPID_PUBLIC_KEY = Deno.env.get("VAPID_PUBLIC_KEY");
    const VAPID_PRIVATE_KEY = Deno.env.get("VAPID_PRIVATE_KEY");
    const VAPID_SUBJECT = Deno.env.get("VAPID_SUBJECT") || "mailto:admin@example.com";
    if (!VAPID_PUBLIC_KEY || !VAPID_PRIVATE_KEY) return reply({error:"کلیدهای VAPID در تنظیمات سرور وارد نشده‌اند."},503);
    const admin = createClient(SUPABASE_URL,SERVICE_KEY,{auth:{persistSession:false}});
    const input = await req.json();
    const action = input.action;
    if (action === "subscribe") {
      const sub=input.subscription;
      if (!sub?.endpoint || typeof sub.endpoint!=="string" || !sub.keys?.p256dh || !sub.keys?.auth) return reply({error:"اشتراک نامعتبر است."},400);
      let endpoint: URL;
      try { endpoint = new URL(sub.endpoint); } catch { return reply({error:"آدرس اشتراک نامعتبر است."},400); }
      if (endpoint.protocol !== "https:" || endpoint.username || endpoint.password || endpoint.hostname === "localhost" || endpoint.hostname.endsWith(".local")) return reply({error:"آدرس سرویس اعلان امن نیست."},400);
      if (sub.endpoint.length > 2048 || sub.keys.p256dh.length > 256 || sub.keys.auth.length > 256) return reply({error:"اطلاعات اشتراک بیش از حد مجاز است."},400);
      const {error}=await admin.from("push_subscriptions").upsert({endpoint:sub.endpoint,subscription:sub,updated_at:new Date().toISOString()},{onConflict:"endpoint",ignoreDuplicates:true});
      if(error) throw error;
      return reply({ok:true});
    }
    if (action === "unsubscribe") {
      const sub=input.subscription;
      if(typeof sub?.endpoint!=="string" || !sub.keys?.p256dh || !sub.keys?.auth) return reply({error:"اطلاعات اشتراک برای خاموش‌کردن لازم است."},400);
      const {data:row,error:readError}=await admin.from("push_subscriptions").select("id,subscription").eq("endpoint",sub.endpoint).maybeSingle();
      if(readError) throw readError;
      if(!row) return reply({ok:true});
      if(row.subscription?.keys?.p256dh !== sub.keys.p256dh || row.subscription?.keys?.auth !== sub.keys.auth) return reply({error:"مالکیت این اشتراک تأیید نشد."},403);
      const {error}=await admin.from("push_subscriptions").delete().eq("id",row.id);
      if(error) throw error;
      return reply({ok:true});
    }
    const auth = req.headers.get("Authorization") || "";
    const token = auth.replace(/^Bearer\s+/i,"");
    if (!token) return reply({error:"ورود مدیر لازم است."},401);
    const userClient=createClient(SUPABASE_URL,Deno.env.get("SUPABASE_ANON_KEY")!,{auth:{persistSession:false}});
    const {data:userData,error:userError}=await userClient.auth.getUser(token);
    if(userError || !userData.user) return reply({error:"نشست مدیر معتبر نیست."},401);
    const {data:adminRow,error:adminError}=await admin.from("admin_users").select("user_id").eq("user_id",userData.user.id).maybeSingle();
    if(adminError || !adminRow) return reply({error:"دسترسی مدیر تأیید نشد."},403);
    let title="لیگ محله", body="";
    if(action==="event") {
      if(!allowedEvents.has(input.event)) return reply({error:"نوع اعلان مجاز نیست."},400);
      title=String(input.title||title).slice(0,60);
      body=String(input.body||"").slice(0,180);
    } else if(action==="send") {
      title=String(input.title||title).slice(0,60);
      body=String(input.body||"").trim().slice(0,180);
    } else return reply({error:"درخواست نامعتبر است."},400);
    if(!body) return reply({error:"متن اعلان خالی است."},400);
    webpush.setVapidDetails(VAPID_SUBJECT,VAPID_PUBLIC_KEY,VAPID_PRIVATE_KEY);
    const {data:rows,error:readError}=await admin.from("push_subscriptions").select("id,endpoint,subscription");
    if(readError) throw readError;
    let sent=0, failed=0;
    const expired:number[]=[];
    for(let i=0;i<rows.length;i+=20) {
      const batch=rows.slice(i,i+20);
      const results=await Promise.allSettled(batch.map(row=>webpush.sendNotification(row.subscription,JSON.stringify({title,body,url:"/#table",tag:action==="event"?input.event:"admin-message"}),{TTL:60*60})));
      results.forEach((result,index)=>{
        if(result.status==="fulfilled") sent++;
        else {
          failed++;
          const status=(result.reason as {statusCode?:number})?.statusCode;
          if(status===404 || status===410) expired.push(batch[index].id);
        }
      });
    }
    if(expired.length) await admin.from("push_subscriptions").delete().in("id",expired);
    return reply({ok:true,sent,failed,removed:expired.length});
  } catch(error) {
    console.error("push-notifications error",error);
    return reply({error:"ارسال اعلان با خطا روبه‌رو شد."},500);
  }
});