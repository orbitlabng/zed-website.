/* ZED website: dark/light theme toggle and gentle scroll reveals. Dark is the default. */
(function () {
  var KEY = 'zed-theme', root = document.documentElement;
  function saved() { try { return localStorage.getItem(KEY); } catch (e) { return null; } }
  function set(t) { root.setAttribute('data-theme', t); try { localStorage.setItem(KEY, t); } catch (e) {} }
  root.setAttribute('data-theme', saved() === 'light' ? 'light' : 'dark');
  var moon = '<svg class="moon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M21 12.8A9 9 0 1 1 11.2 3a7 7 0 0 0 9.8 9.8z"/></svg>';
  var sun = '<svg class="sun" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/></svg>';
  function ready() {
    var host = document.querySelector('.top .acct') || document.querySelector('.top');
    if (host && !document.querySelector('.theme-toggle')) {
      var b = document.createElement('button');
      b.type = 'button'; b.className = 'theme-toggle'; b.title = 'Switch between dark and light';
      b.setAttribute('aria-label', 'Switch between dark and light theme'); b.innerHTML = moon + sun;
      b.addEventListener('click', function () { set(root.getAttribute('data-theme') === 'light' ? 'dark' : 'light'); });
      host.insertBefore(b, host.firstChild);
    }
    if ('IntersectionObserver' in window && !window.matchMedia('(prefers-reduced-motion: reduce)').matches) {
      var io = new IntersectionObserver(function (es) {
        es.forEach(function (e) { if (e.isIntersecting) { e.target.classList.add('in'); io.unobserve(e.target); } });
      }, { rootMargin: '0px 0px -6% 0px', threshold: 0.05 });
      document.querySelectorAll('.card,.shot,.stage,.sechead,.stats>div,.gal figure').forEach(function (el) { el.classList.add('rv'); io.observe(el); });
    }
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', ready); else ready();
})();
