;(function () {
  var probe = document.documentElement && document.documentElement.style
  var declaration = window.CSSStyleDeclaration && window.CSSStyleDeclaration.prototype
  if (!probe || !declaration || 'WebkitAppRegion' in probe) return
  var regions = { drag: 'dashboard-region(drag rectangle)', 'no-drag': 'dashboard-region(control rectangle)' }
  try { Object.defineProperty(declaration, 'WebkitAppRegion', {
    configurable: true,
    get: function () { return this.getPropertyValue('-webkit-dashboard-region') },
    set: function (value) {
      var region = regions[String(value == null ? '' : value).trim()]
      if (region) this.setProperty('-webkit-dashboard-region', region)
      else this.removeProperty('-webkit-dashboard-region')
    }
  }) } catch (e) {}
})();
