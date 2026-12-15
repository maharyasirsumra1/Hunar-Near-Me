'use strict';
const MANIFEST = 'flutter-app-manifest';
const TEMP = 'flutter-temp-cache';
const CACHE_NAME = 'flutter-app-cache';

const RESOURCES = {"canvaskit/canvaskit.js": "140ccb7d34d0a55065fbd422b843add6",
"canvaskit/skwasm_heavy.js": "413f5b2b2d9345f37de148e2544f584f",
"canvaskit/skwasm_heavy.js.symbols": "3c01ec03b5de6d62c34e17014d1decd3",
"canvaskit/chromium/canvaskit.js": "5e27aae346eee469027c80af0751d53d",
"canvaskit/chromium/canvaskit.wasm": "24c77e750a7fa6d474198905249ff506",
"canvaskit/chromium/canvaskit.js.symbols": "193deaca1a1424049326d4a91ad1d88d",
"canvaskit/skwasm.js.symbols": "0088242d10d7e7d6d2649d1fe1bda7c1",
"canvaskit/skwasm.js": "1ef3ea3a0fec4569e5d531da25f34095",
"canvaskit/skwasm.wasm": "264db41426307cfc7fa44b95a7772109",
"canvaskit/skwasm_heavy.wasm": "8034ad26ba2485dab2fd49bdd786837b",
"canvaskit/canvaskit.wasm": "07b9f5853202304d3b0749d9306573cc",
"canvaskit/canvaskit.js.symbols": "58832fbed59e00d2190aa295c4d70360",
"flutter.js": "888483df48293866f9f41d3d9274a779",
"flutter_bootstrap.js": "446d5b009c67bb64c188e68930a24d96",
"index.html": "941c27b35dd64aaf7792c886ef500203",
"/": "941c27b35dd64aaf7792c886ef500203",
"main.dart.js": "55bab53caf03dd20ec2bccdd5d275af9",
"version.json": "ab4a15d809d76014ab3b4ac0f472ac59",
"assets/assets/images/cat_acrepair.png": "e1e0f4aa34e0f3529c8bebf70373e848",
"assets/assets/images/cat_carpenter.png": "99bfd5dcbaba2d675554cebe4aa4deb6",
"assets/assets/images/cat_cleaning.png": "c9ad7eae92049d2e005287ac0092487e",
"assets/assets/images/cat_cook.png": "ab9c863ecfb593ab47428fff6220a2e4",
"assets/assets/images/cat_electrician.png": "f35f7cae20fa810d8c9ce56025a534d3",
"assets/assets/images/cat_gardener.png": "1b300fb2191f8d211e6ebd1aa4431dbd",
"assets/assets/images/cat_mechanic.png": "3a1c6eb1e38a8b46db5f314054445fad",
"assets/assets/images/cat_more.png": "45075afdd0912b453e3196d04d7f16f2",
"assets/assets/images/cat_painter.png": "d5badea2141551a56ba4d31c27337b48",
"assets/assets/images/cat_plumber.png": "300f7abca7cb5024582161370d6489f2",
"assets/assets/images/cat_tutor.png": "30a370cb7f714167abeebb2e922a7b0a",
"assets/assets/images/cat_tailor.png": "5430cd04f603f04fa6efeb1fa5685981",
"assets/assets/images/hero_customer.png": "f75fa6f00a0a9e507ac849b112d84a16",
"assets/assets/images/hero_worker.png": "69044f92c951898cd75f38882685dab1",
"assets/assets/images/hero_workers.png": "46d260a3965396525a42b50f20d3f21a",
"assets/assets/images/services/ac-repair.png": "2c74b5a294b3d77e79d5b3a2ddd3fcbe",
"assets/assets/images/services/carpenter.png": "8e8b5fdbdcb70d8904a1e3a0565c079f",
"assets/assets/images/services/cleaning.png": "3ccdb36b0a0f312dfd97e8577f481ec2",
"assets/assets/images/services/electrician.png": "d6378c778c837721aceab0231ea91900",
"assets/assets/images/services/cook.png": "f0b9391a6fd866b4a2bf294776f93fc0",
"assets/assets/images/services/gardener.png": "eb099fda085a4b81d5bd3e254467bb73",
"assets/assets/images/services/mechanic.png": "439ef7f16cb884365e5a489349c2d996",
"assets/assets/images/services/more.png": "224abf86a2b7ebfcef9290446703b0ce",
"assets/assets/images/services/painter.png": "7091dfc93572e83078789213d93164b7",
"assets/assets/images/services/plumber.png": "2abeb72f6b1960087175fa39e3719d1a",
"assets/assets/images/services/tailor.png": "a81dd59e837c405995a7321b4cb25d19",
"assets/assets/images/services/tutor.png": "edb5074d7ff62e83bc9e11185c0042e7",
"assets/assets/images/services_grid.png": "c0a4a09bb98cf244bfbfb2bce33b277b",
"assets/assets/images/workers_team.png": "eab12aec0331bfc5252029fe78ba08c1",
"assets/assets/logo/hunar_icon.svg": "6deff62405bcca679422cc5c47e88e7f",
"assets/assets/logo/hunar_logo_horizontal.png": "8cabb2feccc7e5b280aafdef5bc759a6",
"assets/assets/logo/hunar_logo_horizontal.svg": "6eba88048efcf11e47970f8d3312c17a",
"assets/assets/logo/hunar_logo_horizontal_urdu.svg": "dcbc40f1d854db88f14447c1f50206ef",
"assets/assets/logo/ic_launcher_background.svg": "25f1b57209effda9648f9e0972f19386",
"assets/assets/logo/ic_launcher_foreground.svg": "784962f16ec35c8810882d4fecc13bb9",
"assets/assets/logo/ic_launcher_monochrome.svg": "f2ddbfcf2cf12ceca939f2f08940b719",
"assets/assets/logo/ic_launcher_background.png": "2994e8c9f66f84ba980103c458033775",
"assets/assets/logo/ic_launcher_foreground.png": "a7eb5e083134a731a53f7ea86b1d989a",
"assets/assets/logo/hunar_icon_1024.png": "db504ac649d123ebbe030620cdfa775f",
"assets/assets/logo/hunar_logo.png": "db504ac649d123ebbe030620cdfa775f",
"assets/assets/logo/ic_launcher_monochrome.png": "79117e313b38c1770185538ed4ff33ff",
"assets/assets/logo/playstore_icon_512.png": "aec22912c3500f75e6e174f98706a409",
"assets/packages/record_web/assets/js/record.worklet.js": "6d247986689d283b7e45ccdf7214c2ff",
"assets/packages/record_web/assets/js/record.fixwebmduration.js": "1f0108ea80c8951ba702ced40cf8cdce",
"assets/packages/flutter_map/lib/assets/flutter_map_logo.png": "208d63cc917af9713fc9572bd5c09362",
"assets/packages/cupertino_icons/assets/CupertinoIcons.ttf": "33b7d9392238c04c131b6ce224e13711",
"assets/fonts/MaterialIcons-Regular.otf": "4f3ae4276e7547f4b175186f5b9771d0",
"assets/shaders/ink_sparkle.frag": "ecc85a2e95f5e9f53123dcaf8cb9b6ce",
"assets/AssetManifest.json": "da5e3f43c1f329795bb8cefd39128325",
"assets/AssetManifest.bin.json": "bcccca2e08707b4fdaa32f88d2155ae9",
"assets/AssetManifest.bin": "29946d9bbb68b3509c1ad051f766de51",
"assets/FontManifest.json": "dc3d03800ccca4601324923c0b1d6d57",
"assets/NOTICES": "fc3e38a7824fafecaf568694f1bb9048",
"icons/Icon-192.png": "7dcf97a53a26fba94918a1468c4f9d75",
"icons/Icon-512.png": "d005ec24d88a4f9eb11523bdc1bb729a",
"icons/Icon-maskable-192.png": "505eb37b3d80afd4d675c4ccba9056fa",
"icons/Icon-maskable-512.png": "c6200f3dc34dbef5e43b341d81aa5ac7",
"favicon.png": "abb89c0ade45387e6c5f2b5dea590569",
"manifest.json": "64813f162e7ca972b245f2fe571128a2",
"vercel.json": "33c08349dfb8045b45ceadfc632eaec4"};
// The application shell files that are downloaded before a service worker can
// start.
const CORE = ["main.dart.js",
"index.html",
"flutter_bootstrap.js",
"assets/AssetManifest.bin.json",
"assets/FontManifest.json"];

// During install, the TEMP cache is populated with the application shell files.
self.addEventListener("install", (event) => {
  self.skipWaiting();
  return event.waitUntil(
    caches.open(TEMP).then((cache) => {
      return cache.addAll(
        CORE.map((value) => new Request(value, {'cache': 'reload'})));
    })
  );
});
// During activate, the cache is populated with the temp files downloaded in
// install. If this service worker is upgrading from one with a saved
// MANIFEST, then use this to retain unchanged resource files.
self.addEventListener("activate", function(event) {
  return event.waitUntil(async function() {
    try {
      var contentCache = await caches.open(CACHE_NAME);
      var tempCache = await caches.open(TEMP);
      var manifestCache = await caches.open(MANIFEST);
      var manifest = await manifestCache.match('manifest');
      // When there is no prior manifest, clear the entire cache.
      if (!manifest) {
        await caches.delete(CACHE_NAME);
        contentCache = await caches.open(CACHE_NAME);
        for (var request of await tempCache.keys()) {
          var response = await tempCache.match(request);
          await contentCache.put(request, response);
        }
        await caches.delete(TEMP);
        // Save the manifest to make future upgrades efficient.
        await manifestCache.put('manifest', new Response(JSON.stringify(RESOURCES)));
        // Claim client to enable caching on first launch
        self.clients.claim();
        return;
      }
      var oldManifest = await manifest.json();
      var origin = self.location.origin;
      for (var request of await contentCache.keys()) {
        var key = request.url.substring(origin.length + 1);
        if (key == "") {
          key = "/";
        }
        // If a resource from the old manifest is not in the new cache, or if
        // the MD5 sum has changed, delete it. Otherwise the resource is left
        // in the cache and can be reused by the new service worker.
        if (!RESOURCES[key] || RESOURCES[key] != oldManifest[key]) {
          await contentCache.delete(request);
        }
      }
      // Populate the cache with the app shell TEMP files, potentially overwriting
      // cache files preserved above.
      for (var request of await tempCache.keys()) {
        var response = await tempCache.match(request);
        await contentCache.put(request, response);
      }
      await caches.delete(TEMP);
      // Save the manifest to make future upgrades efficient.
      await manifestCache.put('manifest', new Response(JSON.stringify(RESOURCES)));
      // Claim client to enable caching on first launch
      self.clients.claim();
      return;
    } catch (err) {
      // On an unhandled exception the state of the cache cannot be guaranteed.
      console.error('Failed to upgrade service worker: ' + err);
      await caches.delete(CACHE_NAME);
      await caches.delete(TEMP);
      await caches.delete(MANIFEST);
    }
  }());
});
// The fetch handler redirects requests for RESOURCE files to the service
// worker cache.
self.addEventListener("fetch", (event) => {
  if (event.request.method !== 'GET') {
    return;
  }
  var origin = self.location.origin;
  var key = event.request.url.substring(origin.length + 1);
  // Redirect URLs to the index.html
  if (key.indexOf('?v=') != -1) {
    key = key.split('?v=')[0];
  }
  if (event.request.url == origin || event.request.url.startsWith(origin + '/#') || key == '') {
    key = '/';
  }
  // If the URL is not the RESOURCE list then return to signal that the
  // browser should take over.
  if (!RESOURCES[key]) {
    return;
  }
  // If the URL is the index.html, perform an online-first request.
  if (key == '/') {
    return onlineFirst(event);
  }
  event.respondWith(caches.open(CACHE_NAME)
    .then((cache) =>  {
      return cache.match(event.request).then((response) => {
        // Either respond with the cached resource, or perform a fetch and
        // lazily populate the cache only if the resource was successfully fetched.
        return response || fetch(event.request).then((response) => {
          if (response && Boolean(response.ok)) {
            cache.put(event.request, response.clone());
          }
          return response;
        });
      })
    })
  );
});
self.addEventListener('message', (event) => {
  // SkipWaiting can be used to immediately activate a waiting service worker.
  // This will also require a page refresh triggered by the main worker.
  if (event.data === 'skipWaiting') {
    self.skipWaiting();
    return;
  }
  if (event.data === 'downloadOffline') {
    downloadOffline();
    return;
  }
});
// Download offline will check the RESOURCES for all files not in the cache
// and populate them.
async function downloadOffline() {
  var resources = [];
  var contentCache = await caches.open(CACHE_NAME);
  var currentContent = {};
  for (var request of await contentCache.keys()) {
    var key = request.url.substring(origin.length + 1);
    if (key == "") {
      key = "/";
    }
    currentContent[key] = true;
  }
  for (var resourceKey of Object.keys(RESOURCES)) {
    if (!currentContent[resourceKey]) {
      resources.push(resourceKey);
    }
  }
  return contentCache.addAll(resources);
}
// Attempt to download the resource online before falling back to
// the offline cache.
function onlineFirst(event) {
  return event.respondWith(
    fetch(event.request).then((response) => {
      return caches.open(CACHE_NAME).then((cache) => {
        cache.put(event.request, response.clone());
        return response;
      });
    }).catch((error) => {
      return caches.open(CACHE_NAME).then((cache) => {
        return cache.match(event.request).then((response) => {
          if (response != null) {
            return response;
          }
          throw error;
        });
      });
    })
  );
}
