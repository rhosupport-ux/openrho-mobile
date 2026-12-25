import CryptoKit
import Foundation
import Testing
@testable import OpenCode

/// The engine's own boxes and the text inside them (`rho/push-cases.json`,
/// sealed by its `PushCrypto.seal` and `message()`).
struct Cases: Decodable {
  struct Case: Decodable {
    var text: String
    var box: String
  }

  var ref: String
  var phonePrivateKey: String
  var serverPublicKey: String
  var cases: [String: Case]

  static func load() throws -> Cases {
    try JSONDecoder().decode(Cases.self, from: Data(pushCasesJSON.utf8))
  }

  func key() throws -> SymmetricKey {
    let phone = try P256.KeyAgreement.PrivateKey(rawRepresentation: #require(Data(base64Encoded: phonePrivateKey)))
    return try NotificationCrypto.sharedKey(privateKey: phone, publicKey: serverPublicKey, ref: ref)
  }

  func message(_ name: String) throws -> PushMessage {
    let item = try #require(cases[name], "\(name) is in the cases")
    return try #require(PushMessage.parse(item.text), "\(name) parses")
  }
}

/// The same boxes the engine seals, opened by the app's own code.
private let pushCasesJSON = #"""
{
 "note": "TEST KEYS, made for this file and used nowhere. Boxes sealed by the engine's own PushCrypto.seal, messages by its own message().",
 "ref": "7c9e6679-7425-40de-944b-e07fc1f90ae7",
 "phonePrivateKey": "pqk+7mDkokgRtYq8jyR8WZsHASGla/woK8MXhMwtLKg=",
 "phonePublicKey": "BCDbj26WuoEmNboagX/1+eTyoCLtigLFNWoAjO9iyIOyPbVTOv8SosU2rWET2u5zwPjWb2E5ySP+jrTh3M3lKBU=",
 "serverPublicKey": "BBD9VsLsGTq6nXQsj5Fni1wy6c0wAitdVOimKYD8vYufASyq2iMW6HfeWKWzOteAIAfA3m1I/f/0RoGv+lNmjRI=",
 "cases": {
  "permission": {
   "text": "{\"v\":1,\"type\":\"permission\",\"id\":\"per_1\",\"time\":1795644290720,\"sessionID\":\"ses_parent\",\"directory\":\"/home/me/shop\",\"attention\":true,\"title\":\"Fix the login bug\",\"body\":\"Needs permission: shell\",\"data\":{\"requestID\":\"per_1\",\"replySessionID\":\"ses_child\",\"action\":\"shell\",\"resources\":[\"git push origin main\"],\"decisions\":[\"once\",\"reject\"]}}",
   "box": "bYy9tygsYFBv7DCdXLA3pcplHWFObg64gvJpUbCJZsM8eDBls00c2biJdk3RV1jfy9hsEdqVvGpzjxgeH7x9afs7OU+Qtiwhd4sXHg0XZbwEf2M8mb1nR1HdEZvbPNP6/EOTp9C6LqE+sORJ9X/rASRHM1vV9af9PJFznJxJL09QHD8rq5kiLy2MuZsVrPBzHYuDQiUpMCbZ5Qj+F54EtCfjMjOentUQYgyIDs42GbdpIFm7LZ2ItFHjJBYf6QJcdZV+GkfOcEs7aldKeKSW7xwzT83B9vD/VZq4p+kD8MQR2eeJpJnVGwOb3vmBrbddtsPM4PxqqG9uvjjwoZDqpYa3WqM/M6+zar1f2x8zGfb+Fx/npqHnbNaU4Sn7msbqrWACcslzZnwYEFBMLjUd1gYhUSlkGt1C6AjgNCY+K/UZPT+2G7zxMLXt+M0+1J+jA+8KPKG3pjOrNkwTryKuL5isPAtpu2imJNE="
  },
  "bigThing": {
   "text": "{\"v\":1,\"type\":\"permission\",\"id\":\"per_2\",\"time\":1795644290720,\"sessionID\":\"ses_parent\",\"directory\":\"/home/me/shop\",\"attention\":true,\"title\":\"Fix the login bug\",\"body\":\"Delete 3 files? No answer means no.\",\"data\":{\"requestID\":\"per_2\",\"replySessionID\":\"ses_parent\",\"action\":\"shell\",\"resources\":[\"rm -r out\"],\"decisions\":[\"once\",\"reject\"],\"message\":\"Delete 3 files?\",\"guard\":{\"mode\":\"ask\",\"asked\":1795644290720,\"always\":[],\"findings\":[]}}}",
   "box": "t4GZd0IiQbxVeUVyLg+6U9fGw548N4B9F+3XTvrWxnZU3bA/eZBfm/sQPj4mYNwuLAGExO3YiSanRsZaRaGHlOdJLOKgXTpI0VbTxituz3o3P1Q2VpYY4V5KM6PDejV/6MxoYQWrsXGuQbQUuYplq0IX6QdNxuep8qOA57zThjGhScuyjf7LL4BtLcbWyH450N0Le8iym+hWslC92gy5Nv6GV29pbfpZUz8FJ7JsmnrlfDPVBepdvWRpmbdgqiehYJQ3RYJvgy3SgLX+QpNVGFGGcLoVfKTxiQJEtFnioBRNXLrBE3tcsNedIIZXBT6HPDPob8AxeEusi4gIMRh7xugAc3bD+b+UUOl/RKkdjUOzeowgotHXZjEvKb/uLfBSZMvpydxktQPXrUCYbOAvDB5gBfdeNtRuVdBrHOexMud8h73as4coXui7dnbbiZ1Cc72hiNHPAn8Zex1ZPBa+7zutXcFzAdofrYKRT7X9rPzdGSSsb4H1cXVA271cLuCE7Y4QRGsgNeYVZDkINhPJ4xfZjGfX6p6dFwP7BN363gQia0kN+10fuYObB/GYmsl1kNddcJh/sCTmYqC6lPZzxai5ep840X+FzfzR3Ozfxw=="
  },
  "question": {
   "text": "{\"v\":1,\"type\":\"form\",\"id\":\"frm_1\",\"time\":1795644290720,\"sessionID\":\"ses_parent\",\"directory\":\"/home/me/shop\",\"attention\":true,\"title\":\"Fix the login bug\",\"body\":\"Which database should the cache use?\",\"data\":{\"formID\":\"frm_1\",\"replySessionID\":\"ses_child\",\"kind\":\"question\",\"fieldCount\":1,\"inlineReply\":true,\"fields\":[{\"key\":\"q0\",\"type\":\"string\",\"title\":\"Database\",\"description\":\"Which database should the cache use?\",\"custom\":true,\"options\":[{\"label\":\"Postgres\"},{\"label\":\"SQLite\",\"value\":\"sqlite\"}]}]}}",
   "box": "EzFCUIA1g2JRKkmFG2mh3pWmaEfN2xsJb7kMVqiPzn8WONTAcOc7Dachpm4eMUB9KLTNYmNIq7kyISTF6+JboHuH/bEnw3Q1ZJu5K6QgleLSRsl3zviI+Bvb8XhIqTX3+UHbOGNB0qqfQId6WgiulvmLewcHn6clBy1lAOVGSb/QRmmrYp2zGKn8XwWosG4iQMO/CQn5202pM5dPLHAavflHNUljJdh3fXAFoT5RBn7tOnVomDNP5+Q46OFkmE+HMTwyfTp6tjH1mINKTWn11paIRmn8sL83FEXVFZ1udXgnufMIBZ0TPOVGjwjKarYvcn3DPz6ailG4U2IQYLVWSFql+hBL+NKbGd7v2n4YWRu0VdlckcaijtJt34AshVnlcrZ50zRTa8lPMeAY8ICvWEtuLo7x9saomHa9TvmngEa9zzik0yIfdaKaRqRKwXV1NExoruu0T9xPN4HP/BDG8+5hKfX6mjwM+WwU2MJYivcBwADodnY6QkC3RipT8mFA1V/Z5+23g1t4hA0HCrTini3pq6g4bUjCGQQIi6M8M+YWQui6B9JOgCEPxp3s28ot2ym5RTtGzgP181K84xgMB+xqF/F05NN8mh0jfVlAwJxS38bMw3e9LdBvoxMskgxknOy+LKeY+UeqeT8JVzPHdl0OdxZ8p9O/TjJgPw+h6+RzpWL5szye5+A8bTzZV/+Y+Q=="
  },
  "finished": {
   "text": "{\"v\":1,\"type\":\"turn\",\"id\":\"ses_parent\",\"time\":1795644290720,\"sessionID\":\"ses_parent\",\"directory\":\"/home/me/shop\",\"title\":\"Fix the login bug\",\"body\":\"Finished\",\"data\":{\"outcome\":\"succeeded\",\"messageID\":\"msg_9\",\"idleMessageID\":\"msg_10\",\"text\":\"The login works again ✓\",\"background\":{\"shell\":1}}}",
   "box": "8Ejq52YsxoWW/DOdw7mR7jEn8oXLgu/uZDIpCRwT2bGcJr83LVCl8m0nHaEsQrShcqsVz5UxzoL08F+FnvA74ggnZyvCeMsB8IrO2mI/TH3lVjJsG6BsYuN2ktebq4YaR5gGUn2TcM+gz8LAV3Ugm0YSU0jWOQPXFeDLyURKgeGF5xfoDgrVI7QgIMgA3lF87Jtx7InYiX0JF85ETVtCSSRcLsY+r80qA8IZWq6ZuN3GQto2zQ7CviWzuk6+LCZ+3xVoAJoGwVGx4f5aA63vrPRdTJ5YMlTpYTyY5Nr+h9OTqs81x5LtO+G+ETHfdGUpxQFyyGqYSJgpY09hnX758cV5D1rnlsKwg1UnisEwP6YVvB07MNsIRvIqZNenxK2AbkWPDFixeL3q5nl1TmRp+HJpvMlt6Dl44IxJDjzNP0445nk="
  },
  "failed": {
   "text": "{\"v\":1,\"type\":\"turn\",\"id\":\"ses_parent\",\"time\":1795644290720,\"sessionID\":\"ses_parent\",\"directory\":\"/home/me/shop\",\"title\":\"Fix the login bug\",\"body\":\"Failed\",\"data\":{\"outcome\":\"failed\",\"messageID\":\"msg_9\",\"idleMessageID\":\"msg_10\",\"error\":{\"type\":\"provider.rate-limit\",\"message\":\"Rate limit exceeded\",\"status\":429,\"retryAfterMs\":30000}}}",
   "box": "28t9VXZe3fYJdzzqs6fi5kVdFck0koNuY3272vnAJbqutRP53h2JrOq8CFo4xYTw+ZGKZWEEGg30AZKL4g+HcbklZgzy0dB2+COzkilwfwPepLe2GbGOs9cSL30XvoYdV6FVK5DAzU0Ls6liQQZw5x5fsmt3ALtjmVFbW2kwi6a3SiwhmcxoPOibd6QG8/C5bNkT6jzq4MBrWKdXm0fFzVmrHvsFm+j865f529W3e+Wcyu+A216BWZEKt74GxPKBYLBhlCVefOUTG6zkG/gV/YMRJEhh2Q7jF78+JUpHTd9BuszfHhZ5c1n8RM8Opz/Z0g56yJG6MxBPuW1bJTqKfsr+qOxh+4vJrT/F79YM9wRT/lQYbYKruGz132oRZgb2H4nX/ntT9jLRmy6/HkTkTUJKipf4N6WTMeu72DdwgpK7rvAWET91tyHb+6kg2peM60/xwEOrR+Y5a4j602OgefqnONMjxKbuIKAM"
  },
  "cut": {
   "text": "{\"v\":1,\"type\":\"permission\",\"id\":\"per_3\",\"time\":1795644290720,\"sessionID\":\"ses_parent\",\"directory\":\"/home/me/shop\",\"attention\":true,\"title\":\"Fix the login bug\",\"body\":\"Needs permission: shell\",\"data\":{\"requestID\":\"per_3\",\"replySessionID\":\"ses_child\",\"action\":\"shell\",\"resources\":[\"echo 0 xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\",\"echo 1 xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\",\"echo 2 xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\",\"echo 3 xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\",\"echo 4 xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\",\"echo 5 xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\",\"echo 6 xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\",\"echo 7 xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\",\"echo 8 xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\",\"echo 9 xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\",\"echo 10 xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\",\"echo 11 xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\",\"echo 12 xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\",\"echo 13 xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\",\"echo 14 xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\",\"echo 15 xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\",\"echo 16 xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\",\"echo 17 xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\",\"echo 18 xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\",\"echo 19 xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\",\"echo 20 xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\",\"echo 21 xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\",\"echo 22 xxxxxxxxxxxxxxxxxxxxxxxxxxx…\"],\"decisions\":[\"once\",\"reject\"],\"resourceCount\":60,\"truncated\":true}}",
   "box": "oXUP78w5AiVyrpgKv37n3/xEDPR+GUynfSYpqYZUmPjwvbbbY9OygVpJs+eMABmuenEbujGNMOgzelFQu93msOmAYC0bxXUW+0EGENlbS8c5WuvPC0Esu4ZCZ6zpOxOL7BlSibbxGhaZW0hJdF21wC0zpIsJLjq6FEgIujw3b1jCR0Bu0l7utDQI2ji2ZkXXKkfFe9T43pJHijp61DrrfJBYylzvc19bUp1KziK1A369PciXVIflngz6DRO5a5H7k4WGBAwYt07gDGsw/kLRbrh4XgaGsXv7hmri94MPW4rLh/oYTywveosWyQ0aYjoexZzcidDfOPdScorbf9AYRh7f+VRwNxWt/EL7jUBbtLnRYboPUdPyzHWujo40s//sYn9Sb096RfX4gCuagMdYNQ08F+K/tByvlNIAoUWsuTNk7c8buuYPzpywe3Xzsu61v+uITGzxQWW8EH+Shhf7OdpYBvwd2Y/E7Lt/FCxEo7okrD3oWdA+LOjdTLmZvvMhrOi2p4Zls1U2In31UB17kmpUGLqJL42vp+HPQZQFgF0hrDuXLrdsR4zq45OPrcHgdKltoyuJY+SU2c/IYMdQ4DPVGBTT6RUIGGnOZuuHhX4yHlFldMps0J5Vm2EqlmnP6zcSBZtZGflMwwFuFWuJqRGd8UlwKlKAZn6T+YShXEOs5NKac4TSeH4LS8QrTJupFw71Q1OA1rtpxSpEmsLoRSH72fKFepQddrm1/uN4gKh4AJ8ytLyOgbuMpdPzvZkDKW5FeMFdDGzDlxDs89dY5P9y6y/6b6dn1VcDzO51rUJJ5sGk2x9zx+5TNraICk4UNjdtBfwqrbtqhu74GFW+vyoTHrTCMAxZnc+Ah4FM11c2e3HTjiVGgTvcV5TlqjKxUuNQV8sffUNQ/Hkf+h2T7oeKTl9R8mZ2d70ziEzDd+EiVyuxCtMhnBIhhHXYNtVcIp41zw6o18KwL8FKLxslyUkEADdoouuZExx+MBIbVc8FFjvhUvJHT2UhsruyqhBpJvMDAiHYxh/bE6EYVMun24uAvVuhMoyEnzKrkUSUdu5kWhRwnZJq4KdymXOY5Z16WUQ08EbqkXiQmx6NOr+OBGFlG6PJqBWZKdeP3rtoaXmdJgCVEbqs61ip2NVbEeIP8tm1IlpZ2qkpkrKDaOPlopMZfb81dIZtP5IPAcsxVs44JF9IcKNC1J1fdg40KDQV69rZBOoghHvuvbFZ7dcS9AfW832dWcW+nmAwMGU/mewFmT/Ih91Yi436SJHH29HEPfbNE+rV/iBO+oUF2OyT6H8XYefJ99KabeDHA/CqnyzCKahBmkHTWWEgqbo4he6r0RKpumXrOpSOPN/97IMhkrfOcs3MXa0okR3T/z5irD9Ykjumo3OZq5XG/uoLcq2Dq4ockhwtEjNgHFC4R1G7FWQ6A0Obr/MV6ydHRzVh2zo5KkxIec0F1KKiS48fSBp2MrFQF00tGFsvjL+DPZAZjV4ZlhyCF2XLMyxLX6MGySr2qqpxNnMAJkQfQvakujq5OBkRHpiXl+cYfmm91iHnYwcIwcQybW7NCeC8L6AgrvJijAcUrLSSEX5iiXsjK/fr6iI0Lmh2FqZMPbPrhBimdF+P0f28xOIPkbuAYfUiIk3kL3qryR/mqg7GtAoJgjRmmhK5fCW4Kyo68g/WJEhwQqlhX31zNhQjyQyZIZPi8eJTANPGDq5IpEaLomdb8SHjUSEc8Akpi84SDRck4ulbsHN+NxXwKUnolLNjh0wfefbGLYB1NqYy5t4lceYxAlBTzB4BH/8Hqak1ys0Ew/OrXFkwsELj1dUgHo7Ve3qk93KuZaYRRVlCOnvhQZvW2ZSa76BJ2uVcNC1LUmjEjXWYgX//P6PdV8g41cvHO9yu4W8tPKPX3vOVgkpnLAno4AmVGBDab2jhfl/D1ibYr1etPE3RhnvqIp4bJNilAeINS6ycLCA8k18n2dDORjNIqhWiAYS1u8wSlHMTl0UfRsXZeTajJ4rlQ5yZ6PhZCOtzx7ESrTHpGrMwpxOxc+xTX8FBoqLjtV18xk+LbvirAPKMcSh8xnBAb03a6Pm566D1OeWTbcGo+TlhPElR+WwWRtZ7FYTq6LYEVo4RvNkqmnuVWniSd7vS8o8qR5UH5mCl9dlEXn6O+NTNEpQHl5u7+EC+O9SSGpw+b5gGEla5MwSlmhqtY4kL8bYh3cm7Yfz6H61Cw6s1e0NgDnOhwpzlVj+m5CR3anymz8OQjo8+1OLdofN1aA8jyXVqO4hs7vvReYySvPuZrMUG/3jIhcZzTEo/uUYCJ/xKVfveefP+3rANDtN5iZIVRvkoklLycihTcSc9kqaL8/2E54KOfltQcf1hbup1DYQ1DPjTmkl2fqSNCL3jlNc5czupYevAJnyXxpXJ/cCnxc2A0s5xKw/Nl1TEnf2LC+krUbaXBpbzNNOCFZAOBkMi1PkTve/zRmjd6bRX+zSB7LtOj6yGQBhG1twtphbbBWb6TivQskqcO01KvM1hVZ6RVpH2hvGu/233JrGXpHWUFhZwXBrvQP6Ob8OrHV0jJrSePGtGESf2DjZ9wEMmLT0OFPzVTvRrUS6LVTaBvqfXCwuaGI/kdNOTmmAFZkSer6UON39QApkyTh9anEqsL/8p4GYVv3XtcjZKUdAYDQALyYkRZVanqB84hNFJ5P6k8WIo6/NPMms8h3ImUdANxN2imMn1RX8zj9+06OGklFruHX7IKqTQEVfK49LNgkvOzvlYLGu23Bn2tE+0H18OhoNwbzdDDu7FIIFEPYfNN/m8i+XW9/lTNrRUbwBtawg+g21aAwlWEithpRoch814pXQXkoc7BchS24Sj6jn0BHg9TVhy+QByQ9MFWySeU8Tsvx+c7HVwxc7r1kZQyLgnBaARJ6YAqXKxqAFbOi2L3Goq52T5EEYc05Z8KcXaX81fLwugo2DInabzMsZ4QQ57xhDFuf9p4znLIWMkidhv4X6Dt6kVLvxcR+KUs33eLmq6XWZpr5kyRpbEwXUV4iiugMfmEv1N6BpEYIFBucwwlwX3fucl4ic2iJvBgzhmznSoLJG6sWCa2Hl+NMgbbfdS+17P1gmxF4mh4Exfs6l4gPYmvIBrh6J++NesdGfoFPHehPVjTs486pQsR30bGk1jfCS+hkgvhU9dTFoU+IVoi7AQaSYJZcyc5Dyo5OFDLwgwuLMrA+Baan+y+ySYixoZYbw6ZRZsxmNNWI9UgJR1AqemhdUuZg3mhDzDyl5FdSxFoX4uIz9AM/vXrwmy0pEBI+X/qHluxOy0DPxrYmAZOB+3yTPheptCLtsxHAusnSYEFbjKHAijZybyvRJT5H4sqwbLgyDt51/BpaldxvZisy4Z+zZAD6oVWW9knPrdiLOVlpQOpeVM3BEWVZyUr6qZL1dJCzji8+ME2wGLZCW9XFmiDMmCMKYgtJsw97CzQDtK+v/Do1uE3FcmRMkRUYmrlcHu7yNcpZ8fRKgMnzoOASXS"
  },
  "plugin": {
   "text": "{\"v\":1,\"type\":\"plugin\",\"id\":\"note_1\",\"time\":1795644290720,\"sessionID\":\"ses_parent\",\"directory\":\"/home/me/shop\",\"title\":\"Fix the login bug\",\"body\":\"Backup done\",\"data\":{}}",
   "box": "FGhcUsShVHsfDKy3WRAglNk3/bbWX+BQuyLYxLmU0Nl0XlApQqC4Fj0mUNyVYTwpa7w1yoeDM7oRcWEgCD7ow+oBa7ZpPNjctPL8tOdgkb9TykB8+ovOkLFkUOFLcNDSk1jAHH0bpUD7eCyCESENSLSDnHrgiYyWUaQyDJ83+9kuAS8yvBHvB4X+KxXxnt9l9n0pvPlN1ZREN9FYhMfSYAC430TixcAP1incY4pu010e38swV115NuJsQWVKnEsqMKVPf88w"
  },
  "clear": {
   "text": "{\"v\":1,\"type\":\"clear\",\"ids\":[\"per_1\"],\"time\":1795644290725}",
   "box": "9s8euD8N4W24mLHysquC9IcKAzgSJAW+khAy/PhG7g1gGTFX3oBuWgn+fBWxSEt/Q85RyXce+GegzuVNNCemC8VAPW124x31f/zf7ltYLv+ulnjmN9L/"
  },
  "unknownType": {
   "text": "{\"v\":1,\"type\":\"agent\",\"id\":\"claude:1\",\"time\":1795644290720,\"attention\":true,\"title\":\"Tests\",\"body\":\"Claude Code asks for your OK\",\"data\":{}}",
   "box": "RSoNqSfoWI4rAFwSK4f9r9r7ZN1T+Xc4BTCJBj9BhowOomSteipE4wgqhQ4x2klyl69FPVVbnMcKZoJKSCSm0WnN7RVaczlI7sw2jmNUPba3pNUcgJ2RCoWB3MYszVh3tjaQczVdCcCa2ktdblFouK3QGe6sw6jb40fvsgeuRy3skD9ewbgoC7sTQ3i9dKKrVE7Ti6NKIfuvcr0QgeKIlyjJCIJfF0ew"
  },
  "unknownVersion": {
   "text": "{\"v\":2,\"type\":\"permission\",\"id\":\"per_9\",\"time\":1795644290720,\"sessionID\":\"ses_parent\",\"title\":\"Fix the login bug\",\"body\":\"Something new\",\"data\":{\"other\":1}}",
   "box": "b0slBQC5AClWmGdMW9m4qe8uObUHQ2zJeSkniQ1SHVh3VYf92gg1/nzdjXnftT/buVARfoTwuIodX6Erxt+DUDH1oT8lMyWxH7O7dTpnkLd7P5AzVdK7StZtPmVpOmoX1934weSuv5/HL33d4Qb0dX+5qOsYQ4qkZ7LdhhBRmGXtvcR0n8a3xrpS2wgxtizq8FCv0HWwnop3wt49mAOkBdzDRf4EgE+WcGXsg21GoXgLbyF0TZdTWg=="
  },
  "noBody": {
   "text": "{\"v\":1,\"type\":\"somethingSilent\",\"id\":\"x\",\"time\":1795644290720}",
   "box": "TiPnBTIkBBZMspEeYl6DL5Yve61PA7i0N7rij6WEaaz3bfkAT8fJ745rrYRmoBADenF1lBgFZg+njisXnpIbvbAtpK88Y5t/WA4U1N1X5CZqWm+yqFtzspcu"
  }
 }
}
"""#

@Test func theEnginesOwnBoxesOpenAsTheirText() throws {
  let all = try Cases.load()
  let key = try all.key()
  #expect(all.cases.count == 11)
  for (name, item) in all.cases {
    let opened = try NotificationCrypto.open(box: item.box, ref: all.ref, key: key)
    #expect(opened == PushMessage.parse(item.text), "\(name)")
  }
}

@Test func wrongKeyWrongRefAndOneChangedBitFail() throws {
  let all = try Cases.load()
  let key = try all.key()
  let item = try #require(all.cases["permission"])
  #expect(throws: (any Error).self) {
    try NotificationCrypto.open(box: item.box, ref: all.ref, key: SymmetricKey(size: .bits256))
  }
  #expect(throws: (any Error).self) {
    try NotificationCrypto.open(box: item.box, ref: "12345678-1234-1234-1234-123456789abd", key: key)
  }
  var tampered = try #require(Data(base64Encoded: item.box))
  tampered[tampered.count - 1] ^= 1
  #expect(throws: (any Error).self) {
    try NotificationCrypto.open(box: tampered.base64EncodedString(), ref: all.ref, key: key)
  }
}

@Test func eachKindShowsAndroidWords() throws {
  let all = try Cases.load()
  func shown(_ name: String) throws -> PushShown {
    try #require(PushShown.from(try all.message(name)), "\(name) shows")
  }

  let permission = try shown("permission")
  #expect(permission.kind == .permission)
  #expect(permission.title == "Fix the login bug")
  #expect(permission.body == "Wants to run a command: git push origin main")

  let bigThing = try shown("bigThing")
  #expect(bigThing.kind == .permission)
  #expect(bigThing.body == "Delete 3 files?")

  let question = try shown("question")
  #expect(question.kind == .question)
  #expect(question.body == "Which database should the cache use?")

  let finished = try shown("finished")
  #expect(finished.kind == .finished)
  #expect(finished.body == "The login works again ✓")

  let failed = try shown("failed")
  #expect(failed.kind == .failed)
  #expect(failed.body == "Rate limited. Try again in 30 seconds.")

  let cut = try shown("cut")
  #expect(cut.kind == .permission)
  #expect(cut.body.hasPrefix("Wants to run 60 commands: echo 0 "))

  let plugin = try shown("plugin")
  #expect(plugin.kind == .other)
  #expect(plugin.title == "Fix the login bug")
  #expect(plugin.body == "Backup done")

  #expect(PushShown.from(try all.message("clear")) == nil)

  let unknownType = try shown("unknownType")
  #expect(unknownType.kind == .other)
  #expect(unknownType.title == "Tests")
  #expect(unknownType.body == "Claude Code asks for your OK")

  let unknownVersion = try shown("unknownVersion")
  #expect(unknownVersion.kind == .other)
  #expect(unknownVersion.title == "Fix the login bug")
  #expect(unknownVersion.body == "Something new")

  let noBody = try shown("noBody")
  #expect(noBody.kind == .other)
  #expect(noBody.title == "OpenRho")
  #expect(noBody.body == "New activity")
}

@Test func hiddenWordsNameOnlyTheKind() throws {
  let all = try Cases.load()
  func pair(_ name: String) throws -> (shown: PushShown, message: PushMessage) {
    let message = try all.message(name)
    return (try #require(PushShown.from(message), "\(name) shows"), message)
  }

  let (permission, permissionMessage) = try pair("permission")
  #expect(permission.hiddenBody == "Needs permission")
  #expect(!permission.hiddenBody.contains("git push origin main"))
  if let body = permissionMessage.body { #expect(!permission.hiddenBody.contains(body)) }

  let (bigThing, bigThingMessage) = try pair("bigThing")
  #expect(bigThing.hiddenBody == "Needs permission")
  if let body = bigThingMessage.body { #expect(!bigThing.hiddenBody.contains(body)) }
  #expect(!bigThing.hiddenBody.contains("rm -r out"))

  let (question, questionMessage) = try pair("question")
  #expect(question.hiddenBody == "Has a question")
  if let body = questionMessage.body { #expect(!question.hiddenBody.contains(body)) }

  #expect(try pair("finished").shown.hiddenBody == "Finished")
  #expect(try pair("failed").shown.hiddenBody == "Failed")
  #expect(try pair("cut").shown.hiddenBody == "Needs permission")
  #expect(try pair("plugin").shown.hiddenBody == "New activity")
  #expect(try pair("unknownType").shown.hiddenBody == "New activity")
  #expect(try pair("unknownVersion").shown.hiddenBody == "New activity")
  #expect(try pair("noBody").shown.hiddenBody == "New activity")

  let (plugin, pluginMessage) = try pair("plugin")
  if let title = pluginMessage.title { #expect(!plugin.hiddenBody.contains(title)) }
  if let body = pluginMessage.body { #expect(!plugin.hiddenBody.contains(body)) }
  let (unknown, unknownMessage) = try pair("unknownType")
  if let title = unknownMessage.title { #expect(!unknown.hiddenBody.contains(title)) }
  if let body = unknownMessage.body { #expect(!unknown.hiddenBody.contains(body)) }
}

@Test func finishedTurnShowsTheEndOfItsAnswerAsPlainText() throws {
  let text = ####"{"v":1,"type":"turn","id":"ses_a","time":1000,"sessionID":"ses_a","title":"Fix the login redirect","body":"Finished","data":{"outcome":"succeeded","text":"### Summary\n\n- **Fixed** the `login` redirect\n- Added a [test](https://example.com)\n\nLet me know if you want anything else.","background":{"shell":2,"subagent":0}}}"####
  let message = try #require(PushMessage.parse(text))
  let shown = try #require(PushShown.from(message))
  #expect(shown.kind == .finished)
  #expect(shown.body == "Let me know if you want anything else.")

  let bullet = try #require(PushMessage.parse(#"{"v":1,"type":"turn","title":"T","data":{"outcome":"succeeded","text":"- **Fixed** the `login` redirect"}}"#))
  #expect(PushShown.from(bullet)?.body == "• Fixed the login redirect")
}

@Test func failedTurnSaysWhy() throws {
  func body(_ error: String) throws -> String {
    let message = try #require(PushMessage.parse("{\"v\":1,\"type\":\"turn\",\"title\":\"T\",\"body\":\"Failed\",\"data\":{\"outcome\":\"failed\",\"error\":" + error + "}}"))
    return try #require(PushShown.from(message)).body
  }
  #expect(try body(#"{"type":"provider.rate-limit","retryAfterMs":300000}"#) == "Rate limited. Try again in 5 minutes.")
  #expect(try body(#"{"type":"provider.auth","message":"401"}"#) == "The provider didn’t accept the sign-in")
  #expect(try body(#"{"type":"tool.execution","message":"Tool crashed"}"#) == "Tool crashed")
  #expect(try body(#"{"type":"tool.execution"}"#) == "Failed")
}

@Test func permissionWordsFollowTheAction() throws {
  func body(_ action: String, resources: String = "[\"README.md\"]", count: Int = 1) throws -> String {
    let text = "{\"v\":1,\"type\":\"permission\",\"title\":\"T\",\"data\":{\"requestID\":\"p\",\"replySessionID\":\"ses_a\",\"action\":\"" + action + "\",\"resources\":" + resources + (count > 1 ? ",\"resourceCount\":\(count)" : "") + "}}"
    let message = try #require(PushMessage.parse(text))
    return try #require(PushShown.from(message)).body
  }
  #expect(try body("edit") == "Wants to edit a file: README.md")
  #expect(try body("read", count: 3) == "Wants to read 3 files: README.md")
  #expect(try body("webfetch", resources: "[\"https://example.com\"]") == "Wants to fetch a page: https://example.com")
  #expect(try body("websearch") == "Wants to search the web: README.md")
  #expect(try body("external_directory") == "Wants to use a folder outside the project: README.md")
  #expect(try body("skill") == "Wants to use skill: README.md")
  #expect(try body("shell", resources: "[\"*\"]", count: 5) == "Wants to run a command")
}

@Test func boxLimitCountsDecodedBytes() throws {
  let key = SymmetricKey(size: .bits256)
  let ref = "12345678-1234-1234-1234-123456789abc"
  let prefix = "{\"v\":1,\"type\":\"plugin\",\"id\":\"limit\",\"time\":1,\"sessionID\":\"ses_limit\",\"title\":\"Ready\",\"body\":\""
  let suffix = "\",\"data\":{}}"
  let body = String(repeating: "x", count: 2700 - 28 - prefix.utf8.count - suffix.utf8.count)
  let aad = Data("\(NotificationCrypto.context):\(ref)".utf8)
  let sealed = try AES.GCM.seal(Data((prefix + body + suffix).utf8), using: key, authenticating: aad)
  let bytes = try #require(sealed.combined)
  #expect(bytes.count == 2700)
  #expect(bytes.base64EncodedString().utf8.count == 3600)
  #expect(try NotificationCrypto.open(box: bytes.base64EncodedString(), ref: ref, key: key).body == body)
  let oversized = try AES.GCM.seal(Data((prefix + body + "x" + suffix).utf8), using: key, authenticating: aad)
  #expect(throws: (any Error).self) {
    try NotificationCrypto.open(box: try #require(oversized.combined).base64EncodedString(), ref: ref, key: key)
  }
}

private func agentMessage(_ data: String) throws -> PushMessage {
  try #require(PushMessage.parse(
    #"{"v":1,"type":"agent","id":"claude:8f2c","time":1000,"attention":true,"title":"Shop","body":"Claude asks for your OK","data":"# + data + "}"
  ))
}

@Test func anotherAgentsPermissionNamesOnlyItsKindWhenHidden() throws {
  let shown = try #require(PushShown.from(agentMessage(#"{"harness":"claude","reason":"permission","externalID":"8f2c"}"#)))
  #expect(shown == PushShown(kind: .permission, title: "Shop", body: "Claude asks for your OK"))
  #expect(shown.hiddenBody == "Needs permission")
  #expect(PushShown.from(try agentMessage(#"{"harness":"codex","reason":"question"}"#))?.hiddenBody == "Has a question")
  #expect(PushShown.from(try agentMessage(#"{"harness":"codex"}"#))?.kind == .other)
}

@Test func aTerminalThatNeedsThePersonNamesItself() throws {
  let message = try #require(PushMessage.parse(
    #"{"v":1,"type":"terminal","id":"terminal:tmux:hq:@2","time":1000,"attention":true,"title":"claude-a","body":"Needs you","data":{"terminal":"tmux:hq:@2"}}"#
  ))
  #expect(message.terminal == "tmux:hq:@2")
  #expect(PushShown.from(message) == PushShown(kind: .question, title: "claude-a", body: "Needs you"))
  #expect(PushMessage.parse(#"{"v":1,"type":"turn","data":{"terminal":"a"}}"#)?.terminal == nil)
}

@Test func onlyClaudeAndCodexHaveAnAppToOpen() throws {
  #expect(try agentMessage(#"{"harness":"claude"}"#).agent?.appURL?.host() == "claude.ai")
  #expect(try agentMessage(#"{"harness":"codex"}"#).agent?.appURL?.host() == "chatgpt.com")
  for data in [#"{"harness":"kimi"}"#, #"{"harness":"grok"}"#, #"{"harness":7}"#, "{}"] {
    #expect(try agentMessage(data).agent?.appURL == nil)
  }
  #expect(PushMessage.parse(#"{"v":1,"type":"turn","data":{"harness":"claude"}}"#)?.agent == nil)
}

@Test func aClearTakesAnotherAgentsMessageAway() throws {
  let message = try agentMessage("{}")
  var ledger = PushLedger()
  let shown = ledger.message(key: PushLedger.ledgerKey(ref: "ref", message: message), time: message.time, now: 0)
  #expect(shown)
  let clear = try #require(PushMessage.parse(#"{"v":1,"type":"clear","ids":["claude:8f2c"],"time":2000}"#))
  let removes = ledger.clear(key: "ref:\(clear.ids[0])", time: clear.time, now: 1)
  #expect(removes)
}

@Test func parsingLeavesOutWhatIsNotAMessage() {
  #expect(PushMessage.parse("not json") == nil)
  #expect(PushMessage.parse(#"{"title":"Fix","body":"Finished","sessionID":"ses_a","status":"succeeded"}"#) == nil)
  #expect(PushMessage.parse(#"{"type":"turn"}"#) == nil)
  let clear = PushMessage.parse(#"{"v":1,"type":"clear","ids":["per_1","frm_2",3],"time":2000,"later":true}"#)
  #expect(clear?.ids == ["per_1", "frm_2"])
  #expect(clear?.time == 2000)
  #expect(PushMessage.parse(#"{"v":1,"type":"turn","sessionID":"../etc"}"#)?.sessionID == nil)
  #expect(PushMessage.parse(#"{"v":"1","type":"turn"}"#) == nil)
}

@Test func ledgerKeepsTheNewerOfTwoMessagesWithOneID() {
  var ledger = PushLedger()
  let first = ledger.message(key: "ref:ses_a", time: 200, now: 0)
  #expect(first)
  let older = ledger.message(key: "ref:ses_a", time: 100, now: 1)
  #expect(!older)
  let same = ledger.message(key: "ref:ses_a", time: 200, now: 1)
  #expect(same)
  let other = ledger.message(key: "ref:ses_b", time: 100, now: 1)
  #expect(other)
}

@Test func ledgerHidesAMessageThatArrivesAfterItsClear() {
  var ledger = PushLedger()
  let cleared = ledger.clear(key: "ref:per_1", time: 300, now: 0)
  #expect(cleared)
  let older = ledger.message(key: "ref:per_1", time: 200, now: 1)
  #expect(!older)
  let same = ledger.message(key: "ref:per_1", time: 300, now: 1)
  #expect(!same)
  let newer = ledger.message(key: "ref:per_1", time: 400, now: 1)
  #expect(newer)
}

@Test func ledgerKeepsANotificationNewerThanTheClear() {
  var ledger = PushLedger()
  let shown = ledger.message(key: "ref:ses_a", time: 500, now: 0)
  #expect(shown)
  let removes = ledger.clear(key: "ref:ses_a", time: 300, now: 1)
  #expect(!removes)
  #expect(ledger.shown["ref:ses_a"] == 500)
  let same = ledger.clear(key: "ref:ses_a", time: 500, now: 2)
  #expect(same)
}

@Test func ledgerForgetsAClearAfterADay() {
  var ledger = PushLedger()
  _ = ledger.clear(key: "ref:per_1", time: 300, now: 0)
  let shows = ledger.message(key: "ref:per_1", time: 200, now: PushLedger.keepMilliseconds + 1)
  #expect(shows)
  #expect(ledger.cleared.isEmpty)
}

@Test func ledgerIsKeptInDefaults() throws {
  let name = "push-ledger-tests-\(UUID().uuidString)"
  let defaults = try #require(UserDefaults(suiteName: name))
  defaults.removePersistentDomain(forName: name)
  let first = PushLedger.update(in: defaults) { $0.message(key: "ref:a", time: 10, now: 1) }
  #expect(first)
  #expect(PushLedger.load(from: defaults)?.shown["ref:a"] == 10)
  let older = PushLedger.update(in: defaults) { $0.message(key: "ref:a", time: 9, now: 2) }
  #expect(!older)
  #expect(PushLedger.load(from: defaults)?.written["ref:a"] == 1)
}
