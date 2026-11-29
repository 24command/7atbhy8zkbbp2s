#pragma once
#import <Foundation/Foundation.h>
// Same source algorithm: take N bytes of the random kana's UTF-8 bytes and
// decode as Shift-JIS. Retail iOS can strip managed CJK encoding providers;
// Foundation provides the conversion without loading another managed assembly.
static inline NSString *PMOSMojibake(NSString *source,NSUInteger count){
 NSData *bytes=[source dataUsingEncoding:NSUTF8StringEncoding];
 count=MIN(count,bytes.length);const unsigned char *p=(const unsigned char *)bytes.bytes;
 NSString *whole=[[NSString alloc]initWithBytes:p length:count encoding:NSShiftJISStringEncoding];
 if(whole)return whole;
 NSMutableString *result=[NSMutableString string];
 for(NSUInteger i=0;i<count;){
  unsigned char b=p[i];BOOL lead=(b>=0x81&&b<=0x9f)||(b>=0xe0&&b<=0xfc);
  NSUInteger n=1;
  if(lead && i+1<count){unsigned char next=p[i+1];if(next>=0x40&&next<=0xfc&&next!=0x7f)n=2;}
  NSString *part=[[NSString alloc]initWithBytes:p+i length:n encoding:NSShiftJISStringEncoding];
  [result appendString:part?:@"\uFFFD"];i+=n;
 }
 return [result copy];
}
