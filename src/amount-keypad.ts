export type AmountOperator = '+' | '−' | '×' | '÷';

const scale = 1000000000000n;
export const amountPattern = /^[0-9]{1,18}(?:\.[0-9]{0,12})?$/;

function scaled(text: string) {
 const [whole, fraction = ''] = text.split('.');
 return BigInt(whole) * scale + BigInt(fraction.padEnd(12, '0'));
}

function round(n: bigint, denominator: bigint) {
 return (n + denominator / 2n) / denominator;
}

export function calculateAmount(left: string, op: AmountOperator, right: string): string {
 if (!amountPattern.test(left) || !amountPattern.test(right)) throw Error('Masukkan angka untuk melanjutkan.');
 const a = scaled(left), b = scaled(right);
 if (op === '÷' && b === 0n) throw Error('Angka tidak bisa dibagi nol.');
 const result = op === '+' ? a + b : op === '−' ? a - b :
  op === '×' ? round(a * b, scale) : round(a * scale, b);
 if (result < 0n) throw Error('Nominal tidak boleh negatif.');
 const whole = String(result / scale);
 if (whole.length > 18) throw Error('Nominal terlalu besar.');
 const fraction = String(result % scale).padStart(12, '0').replace(/0+$/, '');
 return fraction ? whole + '.' + fraction : whole;
}

export function appendAmount(value: string, key: string) {
 if (key === '.') return value.includes('.') ? value : (value || '0') + '.';
 const next = (value + key).replace(/^0+(?=[0-9])/, '');
 return amountPattern.test(next) ? next : value;
}
