self.addEventListener("push", event => {
  let payload = {};
  try { payload = event.data ? event.data.json() : {}; } catch (_) {}
  const title = payload.title || "لیگ محله";
  const options = {
    body: payload.body || "خبر تازه‌ای از لیگ محله داری.",
    icon: "/icon-192.png",
    badge: "/icon-192.png",
    data: { url: payload.url || "/#table" },
    tag: payload.tag || "league-update",
    renotify: true
  };
  event.waitUntil(self.registration.showNotification(title, options));
});
self.addEventListener("notificationclick", event => {
  event.notification.close();
  const target = new URL(event.notification.data?.url || "/#table", self.location.origin).href;
  event.waitUntil(clients.matchAll({type:"window",includeUncontrolled:true}).then(list => {
    for (const client of list) if (client.url.startsWith(self.location.origin) && "focus" in client) {
      client.navigate(target); return client.focus();
    }
    return clients.openWindow(target);
  }));
});