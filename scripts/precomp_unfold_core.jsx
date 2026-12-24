// PrecompUnfold Core Engine for Adobe After Effects
// Inline Unfold / Fold of Precomps with full nesting, parenting, track matte,
// expression, timing, lock, comment, and single-UndoGroup safety.

(function () {
    var TAG_PREFIX = "[[PU:";
    var TAG_SUFFIX = "]]";
    var PROXY_FX_NAME = "[PU] Group Proxy";
    var _puBusy = false;

    function _installTransparentProxy(headerLyr) {
        var origFxActive = true;
        try { origFxActive = !!headerLyr.effectsActive; } catch (e) {}
        var mutedUserFx = [];
        try {
            var parade = headerLyr.property("ADBE Effect Parade");
            if (parade) {
                for (var r = parade.numProperties; r >= 1; r--) {
                    if (parade.property(r).name === PROXY_FX_NAME) {
                        parade.property(r).remove();
                    }
                }
                if (!origFxActive) {
                    for (var eIdx = 1; eIdx <= parade.numProperties; eIdx++) {
                        var ef = parade.property(eIdx);
                        if (ef.enabled) {
                            mutedUserFx.push(eIdx);
                            ef.enabled = false;
                        }
                    }
                    headerLyr.effectsActive = true;
                }
                var proxy = parade.addProperty("ADBE Shift Channels");
                proxy.name = PROXY_FX_NAME;
                proxy.property(1).setValue(10); // Alpha: Full Off
                proxy.property(2).setValue(10); // Red: Full Off
                proxy.property(3).setValue(10); // Green: Full Off
                proxy.property(4).setValue(10); // Blue: Full Off
                return { ok: true, fxa: origFxActive ? 1 : 0, mfx: mutedUserFx.join(",") };
            }
        } catch (err) {}
        // Safe fallback if effect cannot be added
        try { headerLyr.enabled = false; } catch (e2) {}
        return { ok: false, fxa: origFxActive ? 1 : 0, mfx: "" };
    }

    function _removeTransparentProxy(headerLyr, hTag) {
        try {
            var parade = headerLyr.property("ADBE Effect Parade");
            if (parade) {
                for (var r = parade.numProperties; r >= 1; r--) {
                    if (parade.property(r).name === PROXY_FX_NAME) {
                        parade.property(r).remove();
                    }
                }
                if (hTag && hTag.mfx && hTag.mfx.length > 0) {
                    var idxs = hTag.mfx.split(",");
                    for (var k = 0; k < idxs.length; k++) {
                        var idxNum = parseInt(idxs[k], 10);
                        if (!isNaN(idxNum) && idxNum >= 1 && idxNum <= parade.numProperties) {
                            try { parade.property(idxNum).enabled = true; } catch (e2) {}
                        }
                    }
                }
            }
            if (hTag && hTag.fxa === "0") {
                headerLyr.effectsActive = false;
            }
        } catch (e) {}
    }

    function _stripTag(comment) {
        if (!comment) return "";
        var s = String(comment);
        var idx = s.indexOf(TAG_PREFIX);
        if (idx === -1) return s;
        var end = s.indexOf(TAG_SUFFIX, idx);
        if (end === -1) return s.substring(0, idx);
        var before = s.substring(0, idx);
        var after = s.substring(end + TAG_SUFFIX.length);
        if (before.length > 0 && before.charAt(before.length - 1) === " " && after === "") {
            before = before.substring(0, before.length - 1);
        }
        return before + after;
    }

    function _appendTag(userComment, tagBody) {
        var clean = _stripTag(userComment);
        if (clean.length > 0) {
            return clean + " " + TAG_PREFIX + tagBody + TAG_SUFFIX;
        }
        return TAG_PREFIX + tagBody + TAG_SUFFIX;
    }

    function _parseTag(comment) {
        if (!comment) return null;
        var s = String(comment);
        var idx = s.indexOf(TAG_PREFIX);
        if (idx === -1) return null;
        var end = s.indexOf(TAG_SUFFIX, idx + TAG_PREFIX.length);
        if (end === -1) return null;
        var body = s.substring(idx + TAG_PREFIX.length, end);
        var parts = body.split(";");
        if (parts.length === 0) return null;
        var obj = { type: parts[0] };
        for (var i = 1; i < parts.length; i++) {
            var eq = parts[i].indexOf("=");
            if (eq > 0) {
                obj[parts[i].substring(0, eq)] = parts[i].substring(eq + 1);
            }
        }
        return obj;
    }

    function _isPrecompLayer(lyr) {
        try {
            return !!(lyr && lyr.source && (lyr.source instanceof CompItem));
        } catch (e) {
            return false;
        }
    }

    function _findCompById(compId) {
        var idNum = parseInt(compId, 10);
        if (isNaN(idNum)) return null;
        var proj = app.project;
        if (!proj) return null;
        for (var i = 1; i <= proj.numItems; i++) {
            var it = proj.item(i);
            if (it && (it instanceof CompItem) && it.id === idNum) {
                return it;
            }
        }
        return null;
    }

    function _findLayerById(comp, layerId) {
        var idNum = parseInt(layerId, 10);
        if (!comp || isNaN(idNum)) return null;
        for (var i = 1; i <= comp.numLayers; i++) {
            var lyr = comp.layer(i);
            if (lyr && lyr.id === idNum) return lyr;
        }
        return null;
    }

    function _getTrackMatteInfo(lyr, layerIndex) {
        var tmType = TrackMatteType.NO_TRACK_MATTE;
        var tmLayer = null;
        try {
            tmType = lyr.trackMatteType;
        } catch (e) {
            return { type: TrackMatteType.NO_TRACK_MATTE, matteLayer: null };
        }
        if (tmType === TrackMatteType.NO_TRACK_MATTE) {
            return { type: tmType, matteLayer: null };
        }
        try {
            if (typeof lyr.trackMatteLayer !== "undefined") {
                tmLayer = lyr.trackMatteLayer;
            }
        } catch (e2) {
            tmLayer = null;
        }
        if (!tmLayer && layerIndex > 1) {
            try {
                tmLayer = lyr.containingComp.layer(layerIndex - 1);
            } catch (e3) {}
        }
        return { type: tmType, matteLayer: tmLayer };
    }

    function _applyTrackMatte(lyr, matteLayer, tmType) {
        if (!lyr || tmType === TrackMatteType.NO_TRACK_MATTE) return;
        try {
            if (matteLayer && typeof lyr.setTrackMatte === "function") {
                lyr.setTrackMatte(matteLayer, tmType);
                return;
            }
        } catch (e) {}
        try {
            lyr.trackMatteType = tmType;
        } catch (e2) {}
    }

    function _setSafeLocked(lyr, val) {
        try {
            if (lyr.locked !== val) lyr.locked = val;
        } catch (e) {}
    }

    // Collect & temporarily detach expressions on a property tree (fallback only if copyToComp rejects linked expressions)
    function _detachExpressionsRec(propGroup, path, savedList) {
        var n = 0;
        try { n = propGroup.numProperties; } catch (e) { return; }
        for (var i = 1; i <= n; i++) {
            var p = null;
            try { p = propGroup.property(i); } catch (e2) { continue; }
            if (!p) continue;
            var curPath = path.concat([i]);
            if (p.propertyType === PropertyType.PROPERTY) {
                try {
                    if (p.canSetExpression && p.expression && p.expression.length > 0) {
                        savedList.push({
                            path: curPath,
                            expr: p.expression,
                            enabled: !!p.expressionEnabled
                        });
                        p.expression = "";
                    }
                } catch (e3) {}
            } else {
                _detachExpressionsRec(p, curPath, savedList);
            }
        }
    }

    function _restoreExpressions(rootLyr, savedList) {
        for (var k = 0; k < savedList.length; k++) {
            var item = savedList[k];
            var cur = rootLyr;
            for (var s = 0; s < item.path.length; s++) {
                try { cur = cur.property(item.path[s]); } catch (e) { cur = null; break; }
                if (!cur) break;
            }
            if (cur) {
                try {
                    cur.expression = item.expr;
                    cur.expressionEnabled = item.enabled;
                } catch (e2) {}
            }
        }
    }

    // Safely copy srcLyr into destComp while an UndoGroup is open:
    // 1. Temporarily clears srcLyr.parent (AE forbids copyToComp with parent inside UndoGroup)
    // 2. Falls back to temporarily detaching expressions if AE complains about linked expressions
    // 3. Identifies the exact copied layer by new layer.id (never assumes index 1!)
    function _copyLayerToCompSafe(srcLyr, destComp) {
        var seen = {};
        var i;
        for (i = 1; i <= destComp.numLayers; i++) {
            seen[destComp.layer(i).id] = true;
        }

        var wasLocked = !!srcLyr.locked;
        if (wasLocked) _setSafeLocked(srcLyr, false);

        var savedParent = null;
        try { savedParent = srcLyr.parent; } catch (e) { savedParent = null; }
        if (savedParent) {
            try { srcLyr.setParentWithJump(null); } catch (e2) {}
        }

        var detachedExprs = null;
        var copyErr = null;
        try {
            srcLyr.copyToComp(destComp);
        } catch (err1) {
            // Retry with expressions temporarily detached (AE sometimes blocks linked expressions inside UndoGroup)
            detachedExprs = [];
            _detachExpressionsRec(srcLyr, [], detachedExprs);
            try {
                srcLyr.copyToComp(destComp);
            } catch (err2) {
                copyErr = err2;
            }
        }

        // Restore source layer immediately without modifying local transform values
        if (detachedExprs && detachedExprs.length > 0) {
            _restoreExpressions(srcLyr, detachedExprs);
        }
        if (savedParent) {
            try { srcLyr.setParentWithJump(savedParent); } catch (e3) {}
        }
        if (wasLocked) _setSafeLocked(srcLyr, true);

        if (copyErr) throw copyErr;

        // Locate exact newly created layer by ID
        var newLyr = null;
        for (i = 1; i <= destComp.numLayers; i++) {
            var cand = destComp.layer(i);
            if (!seen[cand.id]) {
                newLyr = cand;
                break;
            }
        }

        if (newLyr && detachedExprs && detachedExprs.length > 0) {
            var newWasLocked = !!newLyr.locked;
            if (newWasLocked) _setSafeLocked(newLyr, false);
            _restoreExpressions(newLyr, detachedExprs);
            if (newWasLocked) _setSafeLocked(newLyr, true);
        }

        return newLyr;
    }

    // =========================================================================
    // Live Group Membership & Reorder / Adoption / Eviction Resolver
    // Stored in $.global.__PU_mem so dragging/reordering NEVER pollutes AE Undo!
    // =========================================================================
    if (!$.global.__PU_mem) {
        $.global.__PU_mem = {};
    }

    function _getCompState(compId) {
        var key = String(compId);
        if (!$.global.__PU_mem[key]) {
            $.global.__PU_mem[key] = {
                prevIds: null,
                members: {},
                evicted: {},
                history: []
            };
        }
        return $.global.__PU_mem[key];
    }

    function _cloneSetMap(src) {
        var dst = {};
        for (var g in src) {
            if (!src.hasOwnProperty(g)) continue;
            dst[g] = {};
            for (var k in src[g]) {
                if (src[g].hasOwnProperty(k) && src[g][k]) {
                    dst[g][k] = true;
                }
            }
        }
        return dst;
    }

    function _arraysEqual(a, b) {
        if (!a || !b || a.length !== b.length) return false;
        for (var i = 0; i < a.length; i++) {
            if (a[i] !== b[i]) return false;
        }
        return true;
    }

    function _resolveCompGroups(comp, isUndo) {
        var state = _getCompState(comp.id);
        var n = comp.numLayers;
        var tags = new Array(n + 1);
        var currIds = new Array(n);
        var idToIdx = {};
        var selSet = {};
        var headers = [];
        var gidToHeader = {};

        var i, h, g, k;
        for (i = 1; i <= n; i++) {
            var lyr = comp.layer(i);
            var lid = lyr.id;
            currIds[i - 1] = lid;
            idToIdx[lid] = i;
            try { if (lyr.selected) selSet[lid] = true; } catch (eSel) {}
            var tag = _parseTag(lyr.comment);
            tags[i] = tag;
            if (tag && tag.type === "H" && tag.gid) {
                var hObj = {
                    idx: i,
                    id: lid,
                    gid: tag.gid,
                    pgid: tag.pgid || "",
                    label: lyr.label,
                    endIdx: i,
                    depth: 0
                };
                headers.push(hObj);
                gidToHeader[tag.gid] = hObj;
            }
        }

        var hadPrev = !!(state.prevIds && state.prevIds.length > 0);
        var orderChanged = hadPrev && !_arraysEqual(state.prevIds, currIds);
        var prevIdSet = {};
        if (hadPrev) {
            for (i = 0; i < state.prevIds.length; i++) {
                prevIdSet[state.prevIds[i]] = true;
            }
        }

        // If AE Undo reverted the exact layer order of a previous move, restore previous membership snapshot
        var restoredUndo = false;
        if (isUndo && orderChanged && state.history.length > 0) {
            var topSnap = state.history[state.history.length - 1];
            if (_arraysEqual(topSnap.prevIds, currIds)) {
                state.history.pop();
                state.members = _cloneSetMap(topSnap.members);
                state.evicted = _cloneSetMap(topSnap.evicted);
                restoredUndo = true;
            }
        }

        // Snapshot membership before processing a new order change
        if (!restoredUndo && orderChanged) {
            state.history.push({
                prevIds: state.prevIds.slice(0),
                members: _cloneSetMap(state.members),
                evicted: _cloneSetMap(state.evicted)
            });
            if (state.history.length > 32) {
                state.history.shift();
            }
        }

        // Prune dead gids and deleted layer IDs
        for (g in state.members) {
            if (!state.members.hasOwnProperty(g)) continue;
            if (!gidToHeader[g]) {
                delete state.members[g];
            } else {
                for (k in state.members[g]) {
                    if (state.members[g].hasOwnProperty(k) && !idToIdx[k]) {
                        delete state.members[g][k];
                    }
                }
            }
        }
        for (g in state.evicted) {
            if (!state.evicted.hasOwnProperty(g)) continue;
            if (!gidToHeader[g]) {
                delete state.evicted[g];
            } else {
                for (k in state.evicted[g]) {
                    if (state.evicted[g].hasOwnProperty(k) && !idToIdx[k]) {
                        delete state.evicted[g][k];
                    }
                }
            }
        }

        for (h = 0; h < headers.length; h++) {
            var hg = headers[h].gid;
            if (!state.members[hg]) state.members[hg] = {};
            if (!state.evicted[hg]) state.evicted[hg] = {};
        }

        // Seed membership from live comment tags (respecting explicit evictions; ignoring orphan tags)
        for (i = 1; i <= n; i++) {
            var t = tags[i];
            if (!t) continue;
            var idKey = currIds[i - 1];
            if (t.type === "C" && t.gid && gidToHeader[t.gid]) {
                // If an evicted tagged child is dragged right back under its own header (hIdx+1), re-admit it
                if (!restoredUndo && state.evicted[t.gid][idKey] && selSet[idKey] && i === gidToHeader[t.gid].idx + 1) {
                    delete state.evicted[t.gid][idKey];
                }
                if (!state.evicted[t.gid][idKey]) {
                    state.members[t.gid][idKey] = true;
                }
            } else if (t.type === "H" && t.pgid && gidToHeader[t.pgid]) {
                if (!restoredUndo && state.evicted[t.pgid][idKey] && selSet[idKey] && i === gidToHeader[t.pgid].idx + 1) {
                    delete state.evicted[t.pgid][idKey];
                }
                if (!state.evicted[t.pgid][idKey]) {
                    state.members[t.pgid][idKey] = true;
                }
            }
        }

        // Compute header nesting depth (ignoring evicted parent links)
        for (h = 0; h < headers.length; h++) {
            var curH = headers[h];
            var d = 0;
            var p = curH.pgid;
            var childId = curH.id;
            var safety = 0;
            while (p && gidToHeader[p] && !state.evicted[p][childId] && safety++ < 16) {
                d++;
                childId = gidToHeader[p].id;
                p = gidToHeader[p].pgid;
            }
            curH.depth = d;
        }

        // Helper: collect all transitive owned gids under rootGid (including rootGid)
        function _collectOwnedGids(rootGid) {
            var owned = {};
            owned[rootGid] = true;
            var changed = true;
            var guard = 0;
            while (changed && guard++ < 16) {
                changed = false;
                for (var hi = 0; hi < headers.length; hi++) {
                    var hh = headers[hi];
                    if (owned[hh.gid]) continue;
                    for (var og in owned) {
                        if (owned.hasOwnProperty(og) && state.members[og] && state.members[og][hh.id]) {
                            owned[hh.gid] = true;
                            changed = true;
                            break;
                        }
                    }
                }
            }
            return owned;
        }

        function _isOwnedBy(ownedGids, layerId) {
            for (var og in ownedGids) {
                if (ownedGids.hasOwnProperty(og) && state.members[og] && state.members[og][layerId]) {
                    return true;
                }
            }
            return false;
        }

        // Process headers innermost-first (deepest depth first, then bottom-most index first)
        var procOrder = headers.slice(0);
        procOrder.sort(function (a, b) {
            if (b.depth !== a.depth) return b.depth - a.depth;
            return b.idx - a.idx;
        });

        for (h = 0; h < procOrder.length; h++) {
            var hdr = procOrder[h];
            var gid = hdr.gid;
            var hIdx = hdr.idx;

            // Rule A: Any member moved ABOVE its header leaves the folder
            var toEvictAbove = [];
            for (k in state.members[gid]) {
                if (state.members[gid].hasOwnProperty(k) && state.members[gid][k]) {
                    if (idToIdx[k] && idToIdx[k] < hIdx) {
                        toEvictAbove.push(k);
                    }
                }
            }
            for (i = 0; i < toEvictAbove.length; i++) {
                delete state.members[gid][toEvictAbove[i]];
                state.evicted[gid][toEvictAbove[i]] = true;
            }

            if (!restoredUndo) {
                // Rule B: Analyze any non-member gap between hIdx and the last owned member below hIdx
                var passGuard = 0;
                while (passGuard++ < 8) {
                    var owned = _collectOwnedGids(gid);
                    var maxOwned = hIdx;
                    for (i = hIdx + 1; i <= n; i++) {
                        if (_isOwnedBy(owned, currIds[i - 1])) {
                            maxOwned = i;
                        }
                    }
                    if (maxOwned <= hIdx) break;

                    // Find first non-member gap inside [hIdx+1 .. maxOwned]
                    var gapStart = -1;
                    var gapEnd = -1;
                    for (i = hIdx + 1; i <= maxOwned; i++) {
                        if (!_isOwnedBy(owned, currIds[i - 1])) {
                            gapStart = i;
                            gapEnd = i;
                            while (gapEnd + 1 <= maxOwned && !_isOwnedBy(owned, currIds[gapEnd])) {
                                gapEnd++;
                            }
                            break;
                        }
                    }
                    if (gapStart === -1) break; // Contiguous block: all layers inside [hIdx+1..maxOwned] are members!

                    // Inspect gap layers and owned layers after the gap
                    var gapHasNew = false;
                    var gapHasSel = false;
                    var gapHasUnownedHeader = false;
                    for (i = gapStart; i <= gapEnd; i++) {
                        var gId = currIds[i - 1];
                        if (hadPrev && !prevIdSet[gId]) gapHasNew = true;
                        if (selSet[gId]) gapHasSel = true;
                        if (tags[i] && tags[i].type === "H" && !owned[tags[i].gid]) {
                            gapHasUnownedHeader = true;
                        }
                    }

                    var afterSelIds = [];
                    for (i = gapEnd + 1; i <= maxOwned; i++) {
                        var aId = currIds[i - 1];
                        if (_isOwnedBy(owned, aId) && selSet[aId]) {
                            afterSelIds.push(aId);
                        }
                    }

                    if (hadPrev && !gapHasNew && !gapHasSel && afterSelIds.length > 0) {
                        // Selected member(s) were explicitly dragged DOWN past existing unselected outside layer(s) -> EVICT!
                        for (i = 0; i < afterSelIds.length; i++) {
                            var evId = afterSelIds[i];
                            delete state.members[gid][evId];
                            state.evicted[gid][evId] = true;
                            // If evicted from an inner folder into a parent folder right below a parent sibling, adopt into parent
                            if (hdr.pgid && gidToHeader[hdr.pgid] && !state.evicted[hdr.pgid][hdr.id]) {
                                var gapInParent = false;
                                var pOwned = _collectOwnedGids(hdr.pgid);
                                for (var gi2 = gapStart; gi2 <= gapEnd; gi2++) {
                                    if (_isOwnedBy(pOwned, currIds[gi2 - 1])) {
                                        gapInParent = true;
                                        break;
                                    }
                                }
                                if (gapInParent) {
                                    state.members[hdr.pgid][evId] = true;
                                    delete state.evicted[hdr.pgid][evId];
                                }
                            }
                        }
                    } else if (!gapHasUnownedHeader) {
                        // Layer(s) were created, pasted, or dragged INTO this folder -> ADOPT into gid!
                        for (i = gapStart; i <= gapEnd; i++) {
                            var adId = currIds[i - 1];
                            state.members[gid][adId] = true;
                            delete state.evicted[gid][adId];
                        }
                    } else {
                        // Gap contains an unrelated open folder header: stop expanding past it
                        for (i = gapEnd + 1; i <= maxOwned; i++) {
                            var blkId = currIds[i - 1];
                            if (state.members[gid][blkId]) {
                                delete state.members[gid][blkId];
                                state.evicted[gid][blkId] = true;
                            }
                        }
                    }
                }
            }

            // Final endIdx for this header
            var finalOwned = _collectOwnedGids(gid);
            var endIdx = hIdx;
            for (i = hIdx + 1; i <= n; i++) {
                if (_isOwnedBy(finalOwned, currIds[i - 1])) {
                    endIdx = i;
                }
            }
            hdr.endIdx = endIdx;
        }

        state.prevIds = currIds.slice(0);
        return {
            headers: headers,
            gidToHeader: gidToHeader,
            tags: tags,
            state: state
        };
    }

    // Compute exact span (last owned layer index) of an expanded Header layer at hIdx.
    function _findHeaderBlockEnd(comp, hIdx, gid) {
        var resolved = _resolveCompGroups(comp, false);
        if (resolved.gidToHeader[gid]) {
            return resolved.gidToHeader[gid].endIdx;
        }
        return hIdx;
    }

    function _findOtherOpenHeaderForComp(comp, compId, excludeLayerId) {
        var cidStr = String(compId);
        for (var i = 1; i <= comp.numLayers; i++) {
            var lyr = comp.layer(i);
            if (lyr.id === excludeLayerId) continue;
            var tag = _parseTag(lyr.comment);
            if (tag && tag.type === "H" && tag.cid === cidStr) {
                return lyr;
            }
        }
        return null;
    }

    function _makeGroupId(layerId) {
        var rnd = Math.floor(Math.random() * 90000 + 10000);
        return "g" + layerId + "_" + rnd;
    }

    function _compContainsComp(rootComp, targetCompId, visited) {
        if (!rootComp) return false;
        if (rootComp.id === targetCompId) return true;
        if (!visited) visited = {};
        if (visited[rootComp.id]) return false;
        visited[rootComp.id] = true;
        for (var i = 1; i <= rootComp.numLayers; i++) {
            var lyr = rootComp.layer(i);
            if (_isPrecompLayer(lyr) && lyr.source) {
                if (_compContainsComp(lyr.source, targetCompId, visited)) return true;
            }
        }
        return false;
    }

    function _makeUniqueCompName(baseName) {
        var clean = String(baseName || "Folder").replace(/^\s+|\s+$/g, "");
        if (clean.length === 0) clean = "Folder";
        if (clean.length > 24) clean = clean.substring(0, 24).replace(/\s+$/, "");
        var existing = {};
        if (app.project) {
            for (var i = 1; i <= app.project.numItems; i++) {
                var it = app.project.item(i);
                if (it && (it instanceof CompItem)) {
                    existing[it.name] = true;
                }
            }
        }
        var cand = clean + " Group";
        if (!existing[cand]) return cand;
        for (var n = 2; n < 1000; n++) {
            cand = clean + " Group " + n;
            if (!existing[cand]) return cand;
        }
        return clean + " Group " + Math.floor(Math.random() * 9000 + 1000);
    }

    // =========================================================================
    // UNFOLD: Expand a precomp layer inline directly below itself
    // Assumes caller holds an open UndoGroup!
    // =========================================================================
    function _unfoldPrecomp(comp, headerLyr) {
        if (!_isPrecompLayer(headerLyr)) {
            return { ok: false, error: "Selected layer is not a precomp" };
        }
        var existingTag = _parseTag(headerLyr.comment);
        if (existingTag && existingTag.type === "H") {
            return { ok: false, error: "Already unfolded" };
        }

        var srcComp = headerLyr.source;
        if (srcComp.id === comp.id) {
            return { ok: false, error: "Cannot unfold recursive self-reference" };
        }

        var otherOpen = _findOtherOpenHeaderForComp(comp, srcComp.id, headerLyr.id);
        if (otherOpen) {
            var fRes = _foldPrecomp(comp, otherOpen);
            if (!fRes.ok) return fRes;
            headerLyr = _findLayerById(comp, headerLyr.id);
            if (!headerLyr) return { ok: false, error: "Header lost after sibling fold" };
        }

        // Determine enclosing open group (supports both originally tagged and live-adopted precomps)
        var preResolved = _resolveCompGroups(comp, false);
        var outerPgid = (existingTag && existingTag.type === "C" && existingTag.gid && preResolved.gidToHeader[existingTag.gid])
            ? existingTag.gid
            : "";
        if (!outerPgid) {
            var hCurIdx = headerLyr.index;
            var bestDepth = -1;
            for (var eh = 0; eh < preResolved.headers.length; eh++) {
                var candH = preResolved.headers[eh];
                if (hCurIdx > candH.idx && hCurIdx <= candH.endIdx && candH.depth > bestDepth) {
                    bestDepth = candH.depth;
                    outerPgid = candH.gid;
                }
            }
        }
        var outerHp = (existingTag && existingTag.type === "C" && existingTag.hp) ? existingTag.hp : (outerPgid ? "1" : "0");

        var gid = _makeGroupId(headerLyr.id);
        var dt = headerLyr.startTime;
        var origEnabled = headerLyr.enabled ? 1 : 0;
        var origAudio = 0;
        try { origAudio = headerLyr.audioEnabled ? 1 : 0; } catch (e) {}
        var origLocked = headerLyr.locked ? 1 : 0;

        _setSafeLocked(headerLyr, false);

        var numSrc = srcComp.numLayers;
        var meta = [];
        var i;
        for (i = 1; i <= numSrc; i++) {
            var sLyr = srcComp.layer(i);
            var pIdx = 0;
            try { pIdx = sLyr.parent ? sLyr.parent.index : 0; } catch (e) { pIdx = 0; }
            var tmInfo = _getTrackMatteInfo(sLyr, i);
            var tmIdx = 0;
            if (tmInfo.matteLayer) {
                try { tmIdx = tmInfo.matteLayer.index; } catch (e2) { tmIdx = 0; }
            }
            meta.push({
                src: sLyr,
                parentIdx: pIdx,
                wasLocked: !!sLyr.locked,
                tmType: tmInfo.type,
                tmIdx: tmIdx,
                origComment: sLyr.comment || ""
            });
        }

        // Safely copy all source layers into parent comp (by ID, independent of insertion index!)
        var copied = new Array(numSrc);
        for (i = 0; i < numSrc; i++) {
            copied[i] = _copyLayerToCompSafe(meta[i].src, comp);
            if (!copied[i]) {
                return { ok: false, error: "Failed to copy layer " + (i + 1) };
            }
            _setSafeLocked(copied[i], false);
        }

        // Place copied layers directly after headerLyr in exact order 0..numSrc-1
        for (i = numSrc - 1; i >= 0; i--) {
            copied[i].moveAfter(headerLyr);
        }

        // Apply time shift rigidly (layer bar + keyframes + markers)
        if (Math.abs(dt) > 1e-7) {
            for (i = 0; i < numSrc; i++) {
                try {
                    copied[i].startTime = copied[i].startTime + dt;
                } catch (e) {}
            }
        }

        // Restore internal parenting + attach top-level children to headerLyr using setParentWithJump
        // (keeps exact numeric local coordinates & keyframes intact so children jump into headerLyr's space!)
        var hpFlags = new Array(numSrc);
        for (i = 0; i < numSrc; i++) {
            hpFlags[i] = 0;
            if (meta[i].parentIdx > 0 && meta[i].parentIdx <= numSrc) {
                try {
                    copied[i].setParentWithJump(copied[meta[i].parentIdx - 1]);
                } catch (e) {}
            } else {
                try {
                    copied[i].setParentWithJump(headerLyr);
                    if (copied[i].parent === headerLyr) {
                        hpFlags[i] = 1;
                    }
                } catch (e) {
                    hpFlags[i] = 0;
                }
            }
        }

        // Restore internal Track Mattes
        for (i = 0; i < numSrc; i++) {
            if (meta[i].tmType !== TrackMatteType.NO_TRACK_MATTE && meta[i].tmIdx > 0 && meta[i].tmIdx <= numSrc) {
                _applyTrackMatte(copied[i], copied[meta[i].tmIdx - 1], meta[i].tmType);
            }
        }

        // Tag children and restore lock state
        for (i = 0; i < numSrc; i++) {
            var cTag = "C;gid=" + gid + ";hp=" + hpFlags[i];
            try {
                copied[i].comment = _appendTag(meta[i].origComment, cTag);
            } catch (e) {}
            if (meta[i].wasLocked) {
                _setSafeLocked(copied[i], true);
            }
        }

        // Keep headerLyr.enabled ON so its bounding box & transform handles stay live
        // in the Comp Viewer; zero out its rendered RGBA cleanly via temporary Shift Channels proxy.
        var pxInfo = _installTransparentProxy(headerLyr);
        try { if (headerLyr.hasAudio) headerLyr.audioEnabled = false; } catch (e) {}

        var hTag = "H;gid=" + gid +
            ";cid=" + srcComp.id +
            ";dt=" + dt.toFixed(9) +
            ";ev=" + origEnabled +
            ";ea=" + origAudio +
            ";lk=" + origLocked +
            ";px=" + (pxInfo.ok ? 1 : 0) +
            ";fxa=" + pxInfo.fxa +
            ";mfx=" + pxInfo.mfx +
            ";pgid=" + outerPgid +
            ";pwas=" + outerHp;
        headerLyr.comment = _appendTag(headerLyr.comment, hTag);
        if (origLocked) _setSafeLocked(headerLyr, true);

        // Seed live membership state for the newly unfolded group
        var uState = _getCompState(comp.id);
        uState.members[gid] = {};
        uState.evicted[gid] = {};
        for (i = 0; i < numSrc; i++) {
            if (copied[i]) uState.members[gid][copied[i].id] = true;
        }
        if (outerPgid && uState.members[outerPgid]) {
            uState.members[outerPgid][headerLyr.id] = true;
            if (uState.evicted[outerPgid]) delete uState.evicted[outerPgid][headerLyr.id];
        }
        var postIds = [];
        for (i = 1; i <= comp.numLayers; i++) postIds.push(comp.layer(i).id);
        uState.prevIds = postIds;

        return { ok: true, action: "unfold", gid: gid, count: numSrc };
    }

    // =========================================================================
    // FOLD: Pack unfolded child layers back into the precomp and re-enable header
    // Assumes caller holds an open UndoGroup!
    // =========================================================================
    function _foldPrecomp(comp, headerLyr) {
        var hTag = _parseTag(headerLyr.comment);
        if (!hTag || hTag.type !== "H" || !hTag.gid) {
            return { ok: false, error: "Layer is not an unfolded precomp header" };
        }

        var destComp = null;
        if (_isPrecompLayer(headerLyr)) {
            destComp = headerLyr.source;
        }
        if (!destComp && hTag.cid) {
            destComp = _findCompById(hTag.cid);
        }
        if (!destComp) {
            return { ok: false, error: "Target precomp not found" };
        }

        var headerId = headerLyr.id;
        var gid = hTag.gid;
        var dt = parseFloat(hTag.dt);
        if (isNaN(dt)) dt = headerLyr.startTime;

        // 1. Recursively fold any nested expanded headers inside our block first
        var guard = 0;
        while (guard++ < 64) {
            headerLyr = _findLayerById(comp, headerId);
            if (!headerLyr) return { ok: false, error: "Header lost during nested fold" };
            var hIdx = headerLyr.index;
            var bEnd = _findHeaderBlockEnd(comp, hIdx, gid);
            var nestedHeader = null;
            for (var scan = hIdx + 1; scan <= bEnd; scan++) {
                var st = _parseTag(comp.layer(scan).comment);
                if (st && st.type === "H") {
                    nestedHeader = comp.layer(scan);
                    break;
                }
            }
            if (!nestedHeader) break;
            var nRes = _foldPrecomp(comp, nestedHeader);
            if (!nRes.ok) return nRes;
        }

        // Re-resolve header & block after nested folds
        headerLyr = _findLayerById(comp, headerId);
        if (!headerLyr) return { ok: false, error: "Header lost" };
        var headerIdx = headerLyr.index;
        var blockEnd = _findHeaderBlockEnd(comp, headerIdx, gid);

        var children = [];
        var i;
        for (i = headerIdx + 1; i <= blockEnd; i++) {
            children.push(comp.layer(i));
        }

        var M = children.length;
        var childMeta = [];
        var idToLocalIdx = {};
        for (i = 0; i < M; i++) {
            idToLocalIdx[children[i].id] = i;
        }

        // Capture metadata & convert newly created untagged unparented layers into headerLyr space
        _setSafeLocked(headerLyr, false);
        for (i = 0; i < M; i++) {
            var cLyr = children[i];
            var wasLocked = !!cLyr.locked;
            _setSafeLocked(cLyr, false);
            var cTag = _parseTag(cLyr.comment);
            var isOrigChildOfThisGroup = !!(cTag && cTag.type === "C" && cTag.gid === gid);

            var curParent = null;
            try { curParent = cLyr.parent; } catch (e) { curParent = null; }
            if (!isOrigChildOfThisGroup && !curParent) {
                // Convert newly created or dragged-in CompA layer into headerLyr's local space (preserving visual placement)
                try {
                    cLyr.parent = headerLyr;
                    curParent = cLyr.parent;
                } catch (e2) {}
            }

            var relParent = -1;
            if (curParent && curParent.id !== headerId) {
                if (typeof idToLocalIdx[curParent.id] !== "undefined") {
                    relParent = idToLocalIdx[curParent.id];
                }
            }

            var tmInfo = _getTrackMatteInfo(cLyr, cLyr.index);
            var tmRelIdx = -1;
            if (tmInfo.matteLayer && typeof idToLocalIdx[tmInfo.matteLayer.id] !== "undefined") {
                tmRelIdx = idToLocalIdx[tmInfo.matteLayer.id];
            }

            childMeta.push({
                lyr: cLyr,
                wasLocked: wasLocked,
                relParent: relParent,
                tmType: tmInfo.type,
                tmRelIdx: tmRelIdx,
                cleanComment: _stripTag(cLyr.comment)
            });
        }

        // Record existing old layers in destComp by ID before copying
        var oldIds = [];
        for (i = 1; i <= destComp.numLayers; i++) {
            oldIds.push(destComp.layer(i).id);
        }

        // Safely copy children into destComp
        var newCopies = new Array(M);
        for (i = 0; i < M; i++) {
            newCopies[i] = _copyLayerToCompSafe(childMeta[i].lyr, destComp);
            if (!newCopies[i]) {
                return { ok: false, error: "Failed to copy child back to precomp" };
            }
            _setSafeLocked(newCopies[i], false);
        }

        // Order newCopies at top of destComp in exact order 0..M-1
        for (i = M - 1; i >= 0; i--) {
            newCopies[i].moveToBeginning();
        }

        // Adjust timing & strip tags on new copies inside destComp
        for (i = 0; i < M; i++) {
            var dst = newCopies[i];
            try { dst.comment = childMeta[i].cleanComment; } catch (e) {}
            if (Math.abs(dt) > 1e-7) {
                try { dst.startTime = dst.startTime - dt; } catch (e2) {}
            }
        }

        // Restore internal parenting in destComp (preserving local coordinates & keyframes!)
        for (i = 0; i < M; i++) {
            if (childMeta[i].relParent >= 0) {
                try { newCopies[i].setParentWithJump(newCopies[childMeta[i].relParent]); } catch (e) {}
            } else {
                try { newCopies[i].setParentWithJump(null); } catch (e2) {}
            }
        }

        // Restore internal Track Mattes in destComp
        for (i = 0; i < M; i++) {
            if (childMeta[i].tmType !== TrackMatteType.NO_TRACK_MATTE && childMeta[i].tmRelIdx >= 0) {
                _applyTrackMatte(newCopies[i], newCopies[childMeta[i].tmRelIdx], childMeta[i].tmType);
            }
        }

        // Restore lock states in destComp
        for (i = 0; i < M; i++) {
            if (childMeta[i].wasLocked) {
                _setSafeLocked(newCopies[i], true);
            }
        }

        // Delete old layers in destComp by saved ID
        for (i = oldIds.length - 1; i >= 0; i--) {
            var oldLyr = _findLayerById(destComp, oldIds[i]);
            if (oldLyr) {
                _setSafeLocked(oldLyr, false);
                oldLyr.remove();
            }
        }

        // Remove temporary unfolded copies from parent comp
        for (i = M - 1; i >= 0; i--) {
            var tmpLyr = childMeta[i].lyr;
            if (tmpLyr) {
                _setSafeLocked(tmpLyr, false);
                tmpLyr.remove();
            }
        }

        // Restore header layer proxy, visibility, audio, comment, and lock state
        headerLyr = _findLayerById(comp, headerId);
        if (headerLyr) {
            _setSafeLocked(headerLyr, false);
            _removeTransparentProxy(headerLyr, hTag);
            var origEa = (hTag.ea === "0") ? false : true;
            var origLk = (hTag.lk === "1") ? true : false;
            if (hTag.px !== "1") {
                // Backwards compatibility for headers unfolded before transparent proxy mode
                var origEv = (hTag.ev === "0") ? false : true;
                try { headerLyr.enabled = origEv; } catch (e) {}
            }
            try { if (headerLyr.hasAudio) headerLyr.audioEnabled = origEa; } catch (e2) {}

            var cleanUser = _stripTag(headerLyr.comment);
            if (hTag.pgid && hTag.pgid.length > 0) {
                var pwas = hTag.pwas ? hTag.pwas : "1";
                headerLyr.comment = _appendTag(cleanUser, "C;gid=" + hTag.pgid + ";hp=" + pwas);
            } else {
                headerLyr.comment = cleanUser;
            }
            if (origLk) _setSafeLocked(headerLyr, true);
        }

        // Strip dead [[PU:C;gid=...]] tags from any former children that were dragged out before folding
        for (i = 1; i <= comp.numLayers; i++) {
            var remLyr = comp.layer(i);
            var remTag = _parseTag(remLyr.comment);
            if (remTag && remTag.type === "C" && remTag.gid === gid) {
                var remLocked = !!remLyr.locked;
                if (remLocked) _setSafeLocked(remLyr, false);
                try { remLyr.comment = _stripTag(remLyr.comment); } catch (eClean) {}
                if (remLocked) _setSafeLocked(remLyr, true);
            }
        }

        // Clean up live runtime state for folded gid and refresh prevIds
        var fState = _getCompState(comp.id);
        delete fState.members[gid];
        delete fState.evicted[gid];
        var postFoldIds = [];
        for (i = 1; i <= comp.numLayers; i++) postFoldIds.push(comp.layer(i).id);
        fState.prevIds = postFoldIds;

        return { ok: true, action: "fold", gid: gid, count: M };
    }

    // =========================================================================
    // PUBLIC ENTRYPOINTS (Single UndoGroup, never return inside try/catch!)
    // =========================================================================

    $.global.__PU_toggleByLayerID = function (compItemId, layerId, allowMulti) {
        if (_puBusy) return "ERR:busy";
        _puBusy = true;
        var out = "ERR:unknown";
        var undoOpen = false;
        try {
            var comp = _findCompById(compItemId);
            if (!comp) {
                var act = app.project ? app.project.activeItem : null;
                if (act && (act instanceof CompItem)) comp = act;
            }
            if (!comp) {
                out = "ERR:no_comp";
            } else {
                var target = _findLayerById(comp, layerId);
                if (!target) {
                    out = "ERR:no_layer";
                } else {
                    var targetTag = _parseTag(target.comment);
                    var wantFold = !!(targetTag && targetTag.type === "H");

                    var targetIds = [target.id];
                    if (allowMulti && target.selected && comp.selectedLayers && comp.selectedLayers.length > 1) {
                        var sel = comp.selectedLayers;
                        targetIds = [];
                        for (var s = 0; s < sel.length; s++) {
                            var sl = sel[s];
                            var st = _parseTag(sl.comment);
                            var isOpen = !!(st && st.type === "H");
                            if (wantFold && isOpen) {
                                targetIds.push(sl.id);
                            } else if (!wantFold && !isOpen && _isPrecompLayer(sl)) {
                                targetIds.push(sl.id);
                            }
                        }
                        if (targetIds.length === 0) targetIds = [target.id];
                    }

                    app.beginUndoGroup(wantFold ? "PrecompUnfold: Fold" : "PrecompUnfold: Unfold");
                    undoOpen = true;

                    var doneCount = 0;
                    var lastErr = "";
                    for (var k = targetIds.length - 1; k >= 0; k--) {
                        var cur = _findLayerById(comp, targetIds[k]);
                        if (!cur) continue;
                        var res = wantFold ? _foldPrecomp(comp, cur) : _unfoldPrecomp(comp, cur);
                        if (res.ok) {
                            doneCount++;
                        } else if (res.error) {
                            lastErr = res.error;
                        }
                    }

                    var finalTarget = _findLayerById(comp, layerId);
                    if (finalTarget && targetIds.length === 1) {
                        try {
                            for (var d = 1; d <= comp.numLayers; d++) {
                                if (comp.layer(d).selected) comp.layer(d).selected = false;
                            }
                            finalTarget.selected = true;
                        } catch (eSel) {}
                    }

                    out = (doneCount > 0) ? ("OK:" + (wantFold ? "fold" : "unfold") + ":" + doneCount) : ("ERR:" + (lastErr || "noop"));
                }
            }
        } catch (err) {
            out = "ERR:" + String(err);
        } finally {
            if (undoOpen) {
                try { app.endUndoGroup(); } catch (eEnd) {}
            }
            _puBusy = false;
        }
        return out;
    };

    $.global.__PU_toggleSelected = function () {
        if (_puBusy) return "ERR:busy";
        _puBusy = true;
        var out = "ERR:unknown";
        var undoOpen = false;
        try {
            var comp = app.project ? app.project.activeItem : null;
            if (!comp || !(comp instanceof CompItem)) {
                out = "ERR:no_comp";
            } else {
                var sel = comp.selectedLayers;
                if (!sel || sel.length === 0) {
                    out = "ERR:no_selection";
                } else {
                    var precompIds = [];
                    var anyOpen = false;
                    for (var i = 0; i < sel.length; i++) {
                        var lyr = sel[i];
                        var tag = _parseTag(lyr.comment);
                        if (tag && tag.type === "H") {
                            precompIds.push({ id: lyr.id, open: true });
                            anyOpen = true;
                        } else if (_isPrecompLayer(lyr)) {
                            precompIds.push({ id: lyr.id, open: false });
                        }
                    }
                    if (precompIds.length === 0 && sel.length === 1) {
                        var selIdx = sel[0].index;
                        var resolvedSel = _resolveCompGroups(comp, false);
                        var bestHdr = null;
                        for (var h = 0; h < resolvedSel.headers.length; h++) {
                            var ch = resolvedSel.headers[h];
                            if (selIdx > ch.idx && selIdx <= ch.endIdx) {
                                if (!bestHdr || ch.depth > bestHdr.depth) {
                                    bestHdr = ch;
                                }
                            }
                        }
                        if (bestHdr) {
                            precompIds.push({ id: bestHdr.id, open: true });
                            anyOpen = true;
                        }
                    }

                    if (precompIds.length === 0) {
                        out = "ERR:no_precomp";
                    } else {
                        app.beginUndoGroup(anyOpen ? "PrecompUnfold: Fold" : "PrecompUnfold: Unfold");
                        undoOpen = true;

                        var done = 0;
                        for (var k = precompIds.length - 1; k >= 0; k--) {
                            var cur = _findLayerById(comp, precompIds[k].id);
                            if (!cur) continue;
                            var res = anyOpen
                                ? (precompIds[k].open ? _foldPrecomp(comp, cur) : { ok: false })
                                : (!precompIds[k].open ? _unfoldPrecomp(comp, cur) : { ok: false });
                            if (res.ok) done++;
                        }
                        out = "OK:" + (anyOpen ? "fold" : "unfold") + ":" + done;
                    }
                }
            }
        } catch (err) {
            out = "ERR:" + String(err);
        } finally {
            if (undoOpen) {
                try { app.endUndoGroup(); } catch (eEnd) {}
            }
            _puBusy = false;
        }
        return out;
    };

    $.global.__PU_foldAll = function () {
        if (_puBusy) return "ERR:busy";
        _puBusy = true;
        var out = "ERR:unknown";
        var undoOpen = false;
        try {
            var comp = app.project ? app.project.activeItem : null;
            if (!comp || !(comp instanceof CompItem)) {
                out = "ERR:no_comp";
            } else {
                var topIds = [];
                for (var i = 1; i <= comp.numLayers; i++) {
                    var lyr = comp.layer(i);
                    var tag = _parseTag(lyr.comment);
                    if (tag && tag.type === "H" && (!tag.pgid || tag.pgid === "")) {
                        topIds.push(lyr.id);
                    }
                }
                if (topIds.length === 0) {
                    for (var j = 1; j <= comp.numLayers; j++) {
                        var t2 = _parseTag(comp.layer(j).comment);
                        if (t2 && t2.type === "H") topIds.push(comp.layer(j).id);
                    }
                }
                if (topIds.length === 0) {
                    out = "OK:foldall:0";
                } else {
                    app.beginUndoGroup("PrecompUnfold: Fold All");
                    undoOpen = true;
                    var count = 0;
                    for (var k = topIds.length - 1; k >= 0; k--) {
                        var hLyr = _findLayerById(comp, topIds[k]);
                        if (!hLyr) continue;
                        var r = _foldPrecomp(comp, hLyr);
                        if (r.ok) count++;
                    }
                    out = "OK:foldall:" + count;
                }
            }
        } catch (err) {
            out = "ERR:" + String(err);
        } finally {
            if (undoOpen) {
                try { app.endUndoGroup(); } catch (eEnd) {}
            }
            _puBusy = false;
        }
        return out;
    };

    // =========================================================================
    // GROUP SELECTED INTO OPEN FOLDER: Pre-compose selected layers & unfold!
    // =========================================================================
    $.global.__PU_groupSelectedOpen = function () {
        if (_puBusy) return "ERR:busy";
        _puBusy = true;
        var out = "ERR:unknown";
        var undoOpen = false;
        try {
            var comp = app.project ? app.project.activeItem : null;
            if (!comp || !(comp instanceof CompItem)) {
                out = "ERR:no_comp";
            } else {
                var sel = comp.selectedLayers;
                if (!sel || sel.length === 0) {
                    out = "ERR:no_selection";
                } else {
                    var sorted = [];
                    var i;
                    for (i = 0; i < sel.length; i++) sorted.push(sel[i]);
                    sorted.sort(function (a, b) { return a.index - b.index; });

                    // Detect if all selected layers sit inside the same open folder
                    var preRes = _resolveCompGroups(comp, false);
                    var selIdSet = {};
                    for (i = 0; i < sorted.length; i++) selIdSet[sorted[i].id] = true;

                    // If a selected open folder header's children are also selected, drop redundant children
                    // because folding the header first will pack them cleanly into that header.
                    var openHeaderIds = [];
                    var coveredBySelHeader = {};
                    for (i = 0; i < sorted.length; i++) {
                        var st = _parseTag(sorted[i].comment);
                        if (st && st.type === "H" && st.gid && preRes.gidToHeader[st.gid]) {
                            openHeaderIds.push(sorted[i].id);
                            var hInfo = preRes.gidToHeader[st.gid];
                            for (var ci = hInfo.idx + 1; ci <= hInfo.endIdx; ci++) {
                                coveredBySelHeader[comp.layer(ci).id] = true;
                            }
                        }
                    }

                    var targetIds = [];
                    for (i = 0; i < sorted.length; i++) {
                        if (!coveredBySelHeader[sorted[i].id]) {
                            targetIds.push(sorted[i].id);
                        }
                    }

                    // Determine common enclosing open group (excluding headers we are grouping)
                    var outerGid = "";
                    var outerHeaderId = 0;
                    var bestDepth = -1;
                    for (var h = 0; h < preRes.headers.length; h++) {
                        var candH = preRes.headers[h];
                        if (selIdSet[candH.id]) continue;
                        var allInside = true;
                        for (i = 0; i < targetIds.length; i++) {
                            var tl = _findLayerById(comp, targetIds[i]);
                            if (!tl || tl.index <= candH.idx || tl.index > candH.endIdx) {
                                allInside = false;
                                break;
                            }
                        }
                        if (allInside && candH.depth > bestDepth) {
                            bestDepth = candH.depth;
                            outerGid = candH.gid;
                            outerHeaderId = candH.id;
                        }
                    }

                    var firstLyr = _findLayerById(comp, targetIds[0]);
                    var compName = _makeUniqueCompName(firstLyr ? firstLyr.name : "Folder");

                    app.beginUndoGroup("PrecompUnfold: Group into Open Folder");
                    undoOpen = true;

                    // 1. Fold any selected open folder headers first so they nest cleanly
                    for (i = openHeaderIds.length - 1; i >= 0; i--) {
                        var oh = _findLayerById(comp, openHeaderIds[i]);
                        if (oh) {
                            var ohTag = _parseTag(oh.comment);
                            if (ohTag && ohTag.type === "H") {
                                _foldPrecomp(comp, oh);
                            }
                        }
                    }

                    // 2. Collect final layer indices to precompose & strip temporary PU child tags
                    var indices = [];
                    var lockedStates = [];
                    for (i = 0; i < targetIds.length; i++) {
                        var gl = _findLayerById(comp, targetIds[i]);
                        if (!gl) continue;
                        if (gl.locked) {
                            lockedStates.push(gl.id);
                            _setSafeLocked(gl, false);
                        }
                        var gt = _parseTag(gl.comment);
                        if (gt && gt.type === "C") {
                            try { gl.comment = _stripTag(gl.comment); } catch (eTag) {}
                        }
                        indices.push(gl.index);
                    }
                    indices.sort(function (a, b) { return a - b; });

                    if (indices.length === 0) {
                        out = "ERR:no_layers";
                    } else {
                        var existingLayerIds = {};
                        for (i = 1; i <= comp.numLayers; i++) existingLayerIds[comp.layer(i).id] = true;

                        var newComp = comp.layers.precompose(indices, compName, true);

                        // Locate newly created precomp layer in comp
                        var newPreLyr = null;
                        for (i = 1; i <= comp.numLayers; i++) {
                            var cl = comp.layer(i);
                            if (!existingLayerIds[cl.id] && _isPrecompLayer(cl) && cl.source && cl.source.id === newComp.id) {
                                newPreLyr = cl;
                                break;
                            }
                        }
                        if (!newPreLyr) {
                            for (i = 1; i <= comp.numLayers; i++) {
                                var cl2 = comp.layer(i);
                                if (_isPrecompLayer(cl2) && cl2.source && cl2.source.id === newComp.id) {
                                    newPreLyr = cl2;
                                    break;
                                }
                            }
                        }

                        if (!newPreLyr) {
                            out = "ERR:precomp_not_found";
                        } else {
                            // Preserve nesting inside enclosing open folder if all selected layers came from it
                            if (outerGid && outerHeaderId) {
                                var outerHdr = _findLayerById(comp, outerHeaderId);
                                if (outerHdr) {
                                    var outerHp = "0";
                                    try {
                                        newPreLyr.parent = outerHdr;
                                        if (newPreLyr.parent === outerHdr) outerHp = "1";
                                    } catch (ePar) {}
                                    try {
                                        newPreLyr.comment = _appendTag("", "C;gid=" + outerGid + ";hp=" + outerHp);
                                    } catch (eCmt) {}
                                    var gState = _getCompState(comp.id);
                                    if (!gState.members[outerGid]) gState.members[outerGid] = {};
                                    gState.members[outerGid][newPreLyr.id] = true;
                                }
                            }

                            // Immediately unfold the newly created precomp so it opens as a live folder!
                            var uRes = _unfoldPrecomp(comp, newPreLyr);
                            if (uRes.ok) {
                                var finalHdr = _findLayerById(comp, newPreLyr.id);
                                if (finalHdr) {
                                    try {
                                        for (var d = 1; d <= comp.numLayers; d++) {
                                            if (comp.layer(d).selected) comp.layer(d).selected = false;
                                        }
                                        finalHdr.selected = true;
                                    } catch (eSel2) {}
                                }
                                out = "OK:group:" + indices.length;
                            } else {
                                out = "ERR:" + (uRes.error || "unfold_failed");
                            }
                        }
                    }
                }
            }
        } catch (err) {
            out = "ERR:" + String(err);
        } finally {
            if (undoOpen) {
                try { app.endUndoGroup(); } catch (eEnd) {}
            }
            _puBusy = false;
        }
        return out;
    };

    // =========================================================================
    // DROP SELECTED INTO CLOSED PRECOMP: Move dragged layer(s) into closed folder
    // =========================================================================
    $.global.__PU_dropSelectedIntoPrecomp = function (compItemId, targetLayerId) {
        if (_puBusy) return "ERR:busy";
        _puBusy = true;
        var out = "ERR:unknown";
        var undoOpen = false;
        try {
            var comp = compItemId ? _findCompById(compItemId) : null;
            if (!comp) {
                var act = app.project ? app.project.activeItem : null;
                if (act && (act instanceof CompItem)) comp = act;
            }
            if (!comp) {
                out = "ERR:no_comp";
            } else {
                var targetLyr = _findLayerById(comp, targetLayerId);
                if (!targetLyr || !_isPrecompLayer(targetLyr)) {
                    out = "ERR:invalid_target";
                } else {
                    var targetTag = _parseTag(targetLyr.comment);
                    if (targetTag && targetTag.type === "H") {
                        out = "ERR:target_is_open";
                    } else {
                        var destComp = targetLyr.source;
                        if (!destComp || destComp.id === comp.id) {
                            out = "ERR:invalid_dest_comp";
                        } else {
                            var sel = comp.selectedLayers;
                            if (!sel || sel.length === 0) {
                                out = "ERR:no_selection";
                            } else {
                                var sorted = [];
                                var i;
                                for (i = 0; i < sel.length; i++) {
                                    var sl = sel[i];
                                    if (sl.id === targetLyr.id) continue;
                                    // Prevent circular precomp nesting (dropping A into B when A contains B)
                                    if (_isPrecompLayer(sl) && sl.source && _compContainsComp(sl.source, destComp.id, {})) {
                                        continue;
                                    }
                                    sorted.push(sl);
                                }
                                sorted.sort(function (a, b) { return a.index - b.index; });

                                if (sorted.length === 0) {
                                    out = "ERR:nothing_droppable";
                                } else {
                                    var preRes = _resolveCompGroups(comp, false);
                                    var openHeaderIds = [];
                                    var coveredBySelHeader = {};
                                    for (i = 0; i < sorted.length; i++) {
                                        var st = _parseTag(sorted[i].comment);
                                        if (st && st.type === "H" && st.gid && preRes.gidToHeader[st.gid]) {
                                            openHeaderIds.push(sorted[i].id);
                                            var hInfo = preRes.gidToHeader[st.gid];
                                            for (var ci = hInfo.idx + 1; ci <= hInfo.endIdx; ci++) {
                                                coveredBySelHeader[comp.layer(ci).id] = true;
                                            }
                                        }
                                    }

                                    var dragIds = [];
                                    for (i = 0; i < sorted.length; i++) {
                                        if (!coveredBySelHeader[sorted[i].id]) {
                                            dragIds.push(sorted[i].id);
                                        }
                                    }

                                    app.beginUndoGroup("PrecompUnfold: Drop into Precomp");
                                    undoOpen = true;

                                    // Fold any selected open folder headers first
                                    for (i = openHeaderIds.length - 1; i >= 0; i--) {
                                        var oh = _findLayerById(comp, openHeaderIds[i]);
                                        if (oh) {
                                            var ohTag = _parseTag(oh.comment);
                                            if (ohTag && ohTag.type === "H") {
                                                _foldPrecomp(comp, oh);
                                            }
                                        }
                                    }

                                    targetLyr = _findLayerById(comp, targetLayerId);
                                    if (!targetLyr) {
                                        out = "ERR:target_lost";
                                    } else {
                                        var dragLayers = [];
                                        for (i = 0; i < dragIds.length; i++) {
                                            var dl = _findLayerById(comp, dragIds[i]);
                                            if (dl && dl.id !== targetLyr.id) dragLayers.push(dl);
                                        }
                                        dragLayers.sort(function (a, b) { return a.index - b.index; });

                                        var M = dragLayers.length;
                                        if (M === 0) {
                                            out = "ERR:no_layers";
                                        } else {
                                            var dt = targetLyr.startTime;
                                            var targetId = targetLyr.id;
                                            var targetWasLocked = !!targetLyr.locked;
                                            if (targetWasLocked) _setSafeLocked(targetLyr, false);

                                            var idToLocalIdx = {};
                                            for (i = 0; i < M; i++) idToLocalIdx[dragLayers[i].id] = i;

                                            var dragMeta = [];
                                            for (i = 0; i < M; i++) {
                                                var dLyr = dragLayers[i];
                                                var wasLocked = !!dLyr.locked;
                                                if (wasLocked) _setSafeLocked(dLyr, false);

                                                var curParent = null;
                                                try { curParent = dLyr.parent; } catch (eP) { curParent = null; }
                                                var relParent = -1;
                                                if (curParent && curParent.id !== targetId && typeof idToLocalIdx[curParent.id] !== "undefined") {
                                                    relParent = idToLocalIdx[curParent.id];
                                                }

                                                // Convert unparented (or externally parented) top-level dropped layers into targetLyr's space
                                                // so their visual screen position/scale/rotation stays pixel-identical inside the precomp!
                                                if (relParent < 0 && (!curParent || curParent.id !== targetId)) {
                                                    try {
                                                        dLyr.parent = targetLyr;
                                                    } catch (eRep) {}
                                                }

                                                var tmInfo = _getTrackMatteInfo(dLyr, dLyr.index);
                                                var tmRelIdx = -1;
                                                if (tmInfo.matteLayer && typeof idToLocalIdx[tmInfo.matteLayer.id] !== "undefined") {
                                                    tmRelIdx = idToLocalIdx[tmInfo.matteLayer.id];
                                                }

                                                dragMeta.push({
                                                    lyr: dLyr,
                                                    wasLocked: wasLocked,
                                                    relParent: relParent,
                                                    tmType: tmInfo.type,
                                                    tmRelIdx: tmRelIdx,
                                                    cleanComment: _stripTag(dLyr.comment)
                                                });
                                            }

                                            // Copy all dropped layers into destComp
                                            var newCopies = new Array(M);
                                            var copyFailed = false;
                                            for (i = 0; i < M; i++) {
                                                newCopies[i] = _copyLayerToCompSafe(dragMeta[i].lyr, destComp);
                                                if (!newCopies[i]) {
                                                    copyFailed = true;
                                                    break;
                                                }
                                                _setSafeLocked(newCopies[i], false);
                                            }

                                            if (copyFailed) {
                                                out = "ERR:copy_failed";
                                            } else {
                                                // Insert at top of destComp preserving exact relative order 0..M-1
                                                for (i = M - 1; i >= 0; i--) {
                                                    newCopies[i].moveToBeginning();
                                                }

                                                // Shift startTime into precomp's local timeline & clean comments
                                                for (i = 0; i < M; i++) {
                                                    var dst = newCopies[i];
                                                    try { dst.comment = dragMeta[i].cleanComment; } catch (eC) {}
                                                    if (Math.abs(dt) > 1e-7) {
                                                        try { dst.startTime = dst.startTime - dt; } catch (eT) {}
                                                    }
                                                }

                                                // Restore internal parenting (top-level dropped layers become unparented in destComp)
                                                for (i = 0; i < M; i++) {
                                                    if (dragMeta[i].relParent >= 0) {
                                                        try { newCopies[i].setParentWithJump(newCopies[dragMeta[i].relParent]); } catch (eP2) {}
                                                    } else {
                                                        try { newCopies[i].setParentWithJump(null); } catch (eP3) {}
                                                    }
                                                }

                                                // Restore internal Track Mattes
                                                for (i = 0; i < M; i++) {
                                                    if (dragMeta[i].tmType !== TrackMatteType.NO_TRACK_MATTE && dragMeta[i].tmRelIdx >= 0) {
                                                        _applyTrackMatte(newCopies[i], newCopies[dragMeta[i].tmRelIdx], dragMeta[i].tmType);
                                                    }
                                                }

                                                // Restore lock states in destComp
                                                for (i = 0; i < M; i++) {
                                                    if (dragMeta[i].wasLocked) {
                                                        _setSafeLocked(newCopies[i], true);
                                                    }
                                                }

                                                // Remove moved layers from parent comp
                                                for (i = M - 1; i >= 0; i--) {
                                                    if (dragMeta[i].lyr) {
                                                        _setSafeLocked(dragMeta[i].lyr, false);
                                                        dragMeta[i].lyr.remove();
                                                    }
                                                }

                                                // Restore target lock state & select target precomp folder
                                                targetLyr = _findLayerById(comp, targetId);
                                                if (targetLyr) {
                                                    if (targetWasLocked) _setSafeLocked(targetLyr, true);
                                                    try {
                                                        for (var d2 = 1; d2 <= comp.numLayers; d2++) {
                                                            if (comp.layer(d2).selected) comp.layer(d2).selected = false;
                                                        }
                                                        targetLyr.selected = true;
                                                    } catch (eSel3) {}
                                                }

                                                // Refresh runtime state prevIds
                                                var dState = _getCompState(comp.id);
                                                var postDropIds = [];
                                                for (i = 1; i <= comp.numLayers; i++) postDropIds.push(comp.layer(i).id);
                                                dState.prevIds = postDropIds;

                                                out = "OK:drop:" + M;
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        } catch (err) {
            out = "ERR:" + String(err);
        } finally {
            if (undoOpen) {
                try { app.endUndoGroup(); } catch (eEnd) {}
            }
            _puBusy = false;
        }
        return out;
    };

    // Fast structural scan for C++ AEGP renderer & live reorder/adoption tracker
    $.global.__PU_scanComp = function (compItemId, isUndo) {
        if (_puBusy) return "";
        try {
            var comp = compItemId ? _findCompById(compItemId) : null;
            if (!comp) {
                var act = app.project ? app.project.activeItem : null;
                if (act && (act instanceof CompItem)) comp = act;
            }
            if (!comp) return "";

            var n = comp.numLayers;
            var resolved = _resolveCompGroups(comp, !!isUndo);
            var headers = resolved.headers;
            var tags = resolved.tags;

            var lines = ["COMP|" + comp.id];
            for (var g = 0; g < headers.length; g++) {
                var gh = headers[g];
                lines.push("GRP|" + gh.gid + "|" + gh.id + "|" + gh.depth + "|" + gh.label + "|" + gh.idx + "|" + gh.endIdx);
            }

            for (var r = 1; r <= n; r++) {
                var rl = comp.layer(r);
                var rTag = tags[r];
                var isPre = _isPrecompLayer(rl) ? 1 : 0;
                var isHdr = (rTag && rTag.type === "H") ? 1 : 0;
                var maxDepth = -1;
                var innerGid = "";
                var innerLabel = rl.label;
                var enclosingCount = 0;

                for (var g2 = 0; g2 < headers.length; g2++) {
                    var hg = headers[g2];
                    if (r >= hg.idx && r <= hg.endIdx) {
                        enclosingCount++;
                        if (hg.depth > maxDepth) {
                            maxDepth = hg.depth;
                            innerGid = hg.gid;
                            innerLabel = hg.label;
                        }
                    }
                }

                var indentDepth = 0;
                if (isHdr) {
                    indentDepth = (maxDepth >= 0) ? maxDepth : 0;
                } else if (enclosingCount > 0) {
                    indentDepth = maxDepth + 1;
                }

                if (isPre || isHdr || enclosingCount > 0) {
                    lines.push("LYR|" + rl.id + "|" + r + "|" + isPre + "|" + isHdr + "|" + indentDepth + "|" + innerGid + "|" + innerLabel);
                }
            }

            return lines.join("\n");
        } catch (e) {
            return "";
        }
    };

    $.global.__PU_CORE_VERSION = 4;
})();
