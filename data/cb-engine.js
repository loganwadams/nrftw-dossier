/* Cerim Builder engine: hero stats and outgoing damage, from the game's own curves.
   Only formulas that have been checked against in-game numbers are in here. */
(function (root) {
  'use strict';

  function curve(pts, x) {
    if (x <= pts[0][0]) return pts[0][1];
    var last = pts[pts.length - 1];
    if (x >= last[0]) return last[1];
    for (var i = 1; i < pts.length; i++) {
      if (x <= pts[i][0]) {
        var a = pts[i - 1], b = pts[i];
        return a[1] + (b[1] - a[1]) * (x - a[0]) / (b[0] - a[0]);
      }
    }
    return last[1];
  }

  var HERO = {
    base: { health: 100, stamina: 60, focus: 100, critChance: 0.05, critDamage: 0.5 },
    healthByLevel: [[1, 0], [2, 10], [60, 300]],
    powerByLevel: [[1, 0], [3, 0.2], [45, 2.3], [60, 3.8]],
    staminaByLevel: [[1, 0], [2, 3], [3, 5], [4, 6], [5, 7], [6, 8], [60, 8]]
  };

  var WEAPON_GROWTH = [[1, 0], [12, 2.2], [25, 6.1], [36, 10.5], [39, 12], [40, 13]];
  var ARMOR_TYPE = { head: 0.2, body: 0.4, legs: 0.3, hands: 0.1 };
  var ARMOR_MATERIAL = { cloth: 1, leather: 1.5, mesh: 2, plate: 2.5 };

  function heroStats(level) {
    return {
      health: HERO.base.health + curve(HERO.healthByLevel, level),
      stamina: HERO.base.stamina + curve(HERO.staminaByLevel, level),
      focus: HERO.base.focus,
      power: 1 + curve(HERO.powerByLevel, level),
      critChance: HERO.base.critChance,
      critDamage: HERO.base.critDamage
    };
  }

  /* Listed weapon damage: 10 x weapon-type multiplier x (1 + growth at item level) */
  function weaponDamage(typeMult, itemLevel) {
    return 10 * typeMult * (1 + curve(WEAPON_GROWTH, itemLevel));
  }

  /* A weapon's listed damage is for its card level; at another level it scales by the same growth curve */
  function scaleWeapon(base, fromLevel, toLevel) {
    return base * (1 + curve(WEAPON_GROWTH, toLevel)) / (1 + curve(WEAPON_GROWTH, fromLevel));
  }

  /* Armor piece: slot multiplier x material multiplier x (60 + 20 x item level) */
  function armorValue(slot, material, itemLevel) {
    return ARMOR_TYPE[slot] * ARMOR_MATERIAL[material] * (60 + 20 * itemLevel);
  }

  /* One hit, before the target's armor.
     o.damage       weapon damage for the attack (Damage stat, or Rune Damage for rune attacks)
     o.power        hero Power (1.5 means 150%)
     o.schoolBonus  the bonus for the hit's damage type (0.08 = 8%), physical or lightning etc.
     o.attackMod    the attack's own compounding modifier (Twirl Spin is 1.5)
     o.crit         true for a critical hit
     o.critDamage   critical damage bonus (0.5 = +50%) */
  function hit(o) {
    var amount = o.damage * o.power;
    amount *= 1 + (o.attackMod || 0);
    if (o.crit) amount *= 1 + (o.critDamage == null ? 0.5 : o.critDamage);
    return amount * (1 + (o.schoolBonus || 0));
  }

  /* Enemy armor, only for checking against in-game numbers: the training dummy takes 72.5% */
  var DUMMY_TAKEN = 0.725;

  var api = { curve: curve, heroStats: heroStats, weaponDamage: weaponDamage, scaleWeapon: scaleWeapon,
              armorValue: armorValue, hit: hit, DUMMY_TAKEN: DUMMY_TAKEN };
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
  else root.CBEngine = api;
})(typeof window !== 'undefined' ? window : this);
