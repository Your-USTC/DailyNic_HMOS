import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';

/**
 * CAS 登录与青春科大签名使用的 AES 能力封装：AES-ECB / AES-CBC，PKCS7 填充，密文以 Base64 输出。
 *
 * 注意：ECB 是 CAS 登录页 croypto 协议规定的模式（服务端按 16 字节密钥做 AES-128-ECB），
 * 不是本地数据存储方案；本地敏感数据统一交给 ASSET（见 TgcStore）。
 */

function keyAlgorithm(key: Uint8Array): string {
  switch (key.length) {
    case 16:
      return 'AES128';
    case 24:
      return 'AES192';
    case 32:
      return 'AES256';
    default:
      throw new Error(`unsupported AES key length: ${key.length}`);
  }
}

function transform(opMode: cryptoFramework.CryptoMode, key: Uint8Array, iv: Uint8Array | null,
  input: Uint8Array): Uint8Array {
  const algName = keyAlgorithm(key);
  const cipher = cryptoFramework.createCipher(`${algName}|${iv === null ? 'ECB' : 'CBC'}|PKCS7`);
  const symKey = cryptoFramework.createSymKeyGenerator(algName).convertKeySync({ data: key });
  let params: cryptoFramework.ParamsSpec | null = null;
  if (iv !== null) {
    const ivSpec: cryptoFramework.IvParamsSpec = { algName: 'IvParamsSpec', iv: { data: iv } };
    params = ivSpec;
  }
  cipher.initSync(opMode, symKey, params);
  return cipher.doFinalSync({ data: input }).data;
}

export function encodeUtf8(text: string): Uint8Array {
  return new util.TextEncoder().encodeInto(text);
}

export function decodeUtf8(bytes: Uint8Array): string {
  return util.TextDecoder.create('utf-8').decodeToString(bytes);
}

export function encodeBase64(bytes: Uint8Array): string {
  return new util.Base64Helper().encodeToStringSync(bytes);
}

export function decodeBase64(text: string): Uint8Array {
  return new util.Base64Helper().decodeSync(text);
}

/** AES-ECB 加密，返回 Base64 密文；CAS 的 password / captcha_payload 走这条路径 */
export function aesEcbEncrypt(key: Uint8Array, plainText: string): string {
  return encodeBase64(transform(cryptoFramework.CryptoMode.ENCRYPT_MODE, key, null, encodeUtf8(plainText)));
}

export function aesEcbDecrypt(key: Uint8Array, cipherBase64: string): string {
  return decodeUtf8(transform(cryptoFramework.CryptoMode.DECRYPT_MODE, key, null, decodeBase64(cipherBase64)));
}

/** AES-CBC 加密，返回 Base64 密文；青春科大签名走这条路径 */
export function aesCbcEncrypt(key: Uint8Array, iv: Uint8Array, plainText: string): string {
  return encodeBase64(transform(cryptoFramework.CryptoMode.ENCRYPT_MODE, key, iv, encodeUtf8(plainText)));
}

export function aesCbcDecrypt(key: Uint8Array, iv: Uint8Array, cipherBase64: string): string {
  return decodeUtf8(transform(cryptoFramework.CryptoMode.DECRYPT_MODE, key, iv, decodeBase64(cipherBase64)));
}
