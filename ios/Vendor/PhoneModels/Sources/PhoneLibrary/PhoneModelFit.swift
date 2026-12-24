import Foundation

extension PhoneModelCard {
  /// The memberwise init of a public struct is hidden. Apps and tests need this.
  public init(
    name: String,
    maker: String,
    country: String,
    licence: String,
    repo: String,
    commit: String,
    file: String,
    bytes: Int64,
    sha256: String,
    usesTools: Bool
  ) {
    self.name = name
    self.maker = maker
    self.country = country
    self.licence = licence
    self.repo = repo
    self.commit = commit
    self.file = file
    self.bytes = bytes
    self.sha256 = sha256
    self.usesTools = usesTools
  }

  /// The list we offer, in this order. Checked against the website on 24 Dec 2026.
  /// The website writes the same licences in lower case. These rows keep the spelling below.
  public static let picked: [PhoneModelCard] = [
    PhoneModelCard(
      name: "Qwen3.5 4B",
      maker: "Alibaba",
      country: "China",
      licence: "Apache-2.0",
      repo: "unsloth/Qwen3.5-4B-GGUF",
      commit: "e87f176479d0855a907a41277aca2f8ee7a09523",
      file: "Qwen3.5-4B-Q4_K_M.gguf",
      bytes: 2_740_937_888,
      sha256: "00fe7986ff5f6b463e62455821146049db6f9313603938a70800d1fb69ef11a4",
      usesTools: true
    ),
    PhoneModelCard(
      name: "Ministral 3 3B",
      maker: "Mistral AI",
      country: "France",
      licence: "Apache-2.0",
      repo: "mistralai/Ministral-3-3B-Instruct-2512-GGUF",
      commit: "eb599d408350ea2bb60452cb86be7c7b2fc28227",
      file: "Ministral-3-3B-Instruct-2512-Q4_K_M.gguf",
      bytes: 2_147_023_008,
      sha256: "9ed150d4367e68df0ac8e1540f6ddc65b42d0ee26378329d1ecbca60f93fc5f8",
      usesTools: true
    ),
    PhoneModelCard(
      name: "Gemma 4 E2B",
      maker: "Google",
      country: "United States",
      licence: "Apache-2.0",
      repo: "unsloth/gemma-4-E2B-it-GGUF",
      commit: "0314792d7f1f7e229411f620751375812bb9faf2",
      file: "gemma-4-E2B-it-Q4_K_M.gguf",
      bytes: 3_106_738_272,
      sha256: "740185b21d22ceb83a11c3aa62ad5842ef32c70f6096d756bbee85a1e4ec34b8",
      usesTools: false
    ),
    PhoneModelCard(
      name: "Granite 4.2 3B",
      maker: "IBM",
      country: "United States",
      licence: "Apache-2.0",
      repo: "ibm-granite/granite-4.2-3b-GGUF",
      commit: "c40945d71cd90f249a56985e8155551a9188dc30",
      file: "granite-4.2-3b-Q4_K_M.gguf",
      bytes: 2_244_011_552,
      sha256: "e0406663965846ae22a403456eb826ccce5f450840491f71952f18a7cb78e7d5",
      usesTools: false
    ),
    PhoneModelCard(
      name: "SmolLM3 3B",
      maker: "Hugging Face",
      country: "United States and France",
      licence: "Apache-2.0",
      repo: "ggml-org/SmolLM3-3B-GGUF",
      commit: "4965cb60b150737b68a0408c36aeefb65078f894",
      file: "SmolLM3-Q4_K_M.gguf",
      bytes: 1_915_305_312,
      sha256: "8334b850b7bd46238c16b0c550df2138f0889bf433809008cc17a8b05761863e",
      usesTools: false
    ),
    PhoneModelCard(
      name: "Phi-4 mini",
      maker: "Microsoft",
      country: "United States",
      licence: "MIT",
      repo: "unsloth/Phi-4-mini-instruct-GGUF",
      commit: "78eb92a46fc37e6b524df991ed9aca9bc6aa7b80",
      file: "Phi-4-mini-instruct-Q4_K_M.gguf",
      bytes: 2_491_874_272,
      sha256: "88c00229914083cd112853aab84ed51b87bdf6b9ce42f532d8c85c7c63b1730a",
      usesTools: false
    ),
    PhoneModelCard(
      name: "Qwen3.5 2B",
      maker: "Alibaba",
      country: "China",
      licence: "Apache-2.0",
      repo: "unsloth/Qwen3.5-2B-GGUF",
      commit: "f6d5376be1edb4d416d56da11e5397a961aca8ae",
      file: "Qwen3.5-2B-Q4_K_M.gguf",
      bytes: 1_280_835_840,
      sha256: "aaf42c8b7c3cab2bf3d69c355048d4a0ee9973d48f16c731c0520ee914699223",
      usesTools: false
    ),
    PhoneModelCard(
      name: "Qwen3.5 0.8B",
      maker: "Alibaba",
      country: "China",
      licence: "Apache-2.0",
      repo: "unsloth/Qwen3.5-0.8B-GGUF",
      commit: "6ab461498e2023f6e3c1baea90a8f0fe38ab64d0",
      file: "Qwen3.5-0.8B-Q4_K_M.gguf",
      bytes: 532_517_120,
      sha256: "bd258782e35f7f458f8aced1adc053e6e92e89bc735ba3be89d38a06121dc517",
      usesTools: false
    ),
  ]

  /// Will this file run well, slowly, or not at all on a phone with this much memory, in bytes.
  public func verdict(phoneMemory bytes: Int64) -> PhoneModelVerdict {
    PhoneModelFit.verdict(fileBytes: self.bytes, phoneMemory: bytes)
  }
}

extension PhoneModelHit {
  public init(repo: String, downloads: Int, isGated: Bool) {
    self.repo = repo
    self.downloads = downloads
    self.isGated = isGated
  }
}

extension PhoneModelFailure {
  /// Words for a person. No codes.
  public var words: String {
    switch self {
    case .noSpace:
      return "There is not enough free space on this phone."
    case .needsWiFi:
      return "This download needs Wi-Fi."
    case .offline:
      return "This phone is not on the internet."
    case .gated:
      return "The maker wants you to accept their terms on the website first."
    case .gone:
      return "That model file is no longer there."
    case .wrongFile:
      return "The file did not match. It was thrown away."
    case .other(let text):
      return text
    }
  }
}

/// How much memory a model file needs. One function. The numbers are to be replaced by measured ones.
public enum PhoneModelFit {
  /// 1.15, as a fraction, so the sum does not drift.
  public static let sizeNumerator: Int64 = 115
  /// 1.15, as a fraction, so the sum does not drift.
  public static let sizeDenominator: Int64 = 100
  /// Extra room beside the file. To be replaced by measured ones.
  public static let overheadBytes: Int64 = 700 * 1024 * 1024
  /// At most this share of the phone's memory: runs well. To be replaced by measured ones.
  public static let wellShare: Double = 0.45
  /// At most this share, and over the well share: runs slowly. To be replaced by measured ones.
  public static let slowlyShare: Double = 0.60

  public static func needs(fileBytes: Int64) -> Int64 {
    (fileBytes * sizeNumerator) / sizeDenominator + overheadBytes
  }

  public static func verdict(fileBytes: Int64, phoneMemory bytes: Int64) -> PhoneModelVerdict {
    let need = needs(fileBytes: fileBytes)
    if Double(need) <= wellShare * Double(bytes) { return .well }
    if Double(need) <= slowlyShare * Double(bytes) { return .slowly }
    return .no
  }
}
