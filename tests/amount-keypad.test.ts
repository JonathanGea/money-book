import test from 'node:test';
import assert from 'node:assert/strict';
import {appendAmount, calculateAmount} from '../src/amount-keypad.ts';

test('amount keys preserve decimal input and normalize leading zeros', ()=>{
 assert.equal(appendAmount('12','000'),'12000');
 assert.equal(appendAmount('0','000'),'0');
 assert.equal(appendAmount('','.'),'0.');
 assert.equal(appendAmount('0.1','.'),'0.1');
 assert.equal(appendAmount('123456789012345678','1'),'123456789012345678');
});

test('amount arithmetic uses exact decimal input and rounds at ledger precision', ()=>{
 assert.equal(calculateAmount('0.1','+','0.2'),'0.3');
 assert.equal(calculateAmount('15000','−','2250'),'12750');
 assert.equal(calculateAmount('12500','×','4'),'50000');
 assert.equal(calculateAmount('18000','÷','3'),'6000');
 assert.equal(calculateAmount('2','÷','3'),'0.666666666667');
 assert.throws(()=>calculateAmount('4','÷','0'),/dibagi nol/);
 assert.throws(()=>calculateAmount('4','−','5'),/negatif/);
 assert.throws(()=>calculateAmount('999999999999999999','+','1'),/terlalu besar/);
});
