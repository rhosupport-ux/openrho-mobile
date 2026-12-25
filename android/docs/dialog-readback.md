# The "no" buttons, read back into English

`scripts/dialog_buttons.py` (run by `scripts/check.sh`) fails when two buttons of one dialog read the same in any language.
It cannot tell what a word means. This page is that: for every language, what the three "no" buttons say, put back into
English by Claude, in its own words. Cancel and Dismiss are the buttons next to Delete, Remove, Stop and Pay; Not Now answers
a question the app asked. **Claude read these, not a native speaker**: the rare languages (dz, tg, tk, my, lo, km, ka, hy, si, mn)
are the least sure. Print the words again with `python3 scripts/dialog_buttons.py --table`.

| Language | Cancel | Dismiss | Not now |
|---|---|---|---|
| am | cancel / let it be | send away, dismiss | not now |
| az | cancel | close | not now |
| bg | cancel | reject, set aside | not now |
| bn | cancel | dismiss, set aside | not now |
| bs | cancel | discard | not now |
| ca | cancel | discard | not now |
| cs | cancel | skip | not now |
| da | cancel | skip | not now |
| de | cancel | discard | not now |
| dz | void it, cancel | count it as nothing | not now |
| el | cancel | skip, ignore | not now |
| es | cancel | discard | not now |
| et | cancel, call off | give up on it | not now |
| fi | cancel | reject | not now |
| fo | cancel | shut | not now |
| fr | cancel | ignore | not now |
| hi | cancel | dismiss | not now |
| hr | cancel | discard | not now |
| hu | "not after all" (cancel) | throw out, set aside | not now |
| hy | cancel | close | not now |
| in | cancel | close | later |
| is | cancel, back out | close | not now |
| it | cancel | ignore | not now |
| ja | cancel | close | "not now" |
| ka | cancel | leave it, let go | not now |
| km | give up | push away, dismiss | not now |
| ko | cancel | close | later |
| lo | cancel | close | not yet |
| lt | cancel | refuse | not now |
| lv | cancel | close | not now |
| mk | cancel | cast off, dismiss | not now |
| mn | cancel | close | not now |
| ms | cancel | disregard | not now |
| my | do not do it any more, cancel | dismiss | not now |
| nb | cancel | reject | not now |
| ne | cancel | dismiss | not now |
| nl | cancel | disregard | not now |
| pl | cancel | reject, wave off | not now |
| pt-rBR | cancel | discard | not now |
| ro | cancel | close | not now |
| ru | cancel | close | not now |
| si | cancel | set aside | not now |
| sk | cancel | close | not now |
| sl | cancel | let go, leave | not now |
| sq | cancel | skip | not now |
| sr | cancel | discard | not now |
| sv | cancel | dismiss | not now |
| tg | cancel | reject | not now |
| th | cancel | close | leave it for now |
| tk | cancel | take it off the work | not now |
| tr | cancel | close | not now |
| uk | cancel | reject | not now |
| uz | cancel | skip | not now |
| vi | cancel | skip, let go | leave for later |
| zh-rCN | cancel | ignore | not for now |
| zh-rTW | cancel | ignore | not for now |

None of them reads as delete, remove, stop, sign out, allow or pay. The two that did (Amharic Cancel = Delete, Hindi Dismiss = Delete,
both in the signed 1.1) are mended, and Czech, Danish, Albanian and Uzbek Dismiss (was the word for Deny or for Remove; now "skip", not "close", because that button refuses the agent's question), Slovenian Dismiss (was "forgive"), Turkmen Cancel (was an unclear word) and Albanian Dismiss
(was "remove it") were set to plainer words in the same change.
