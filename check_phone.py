"""Test only the six channels used by H6Link 0.2."""
import h6link

if __name__ == '__main__':
    print('H6Link 0.2  /  iPhone USB 测试')
    print('请先退出其他车联应用，保持 H6Link 在前台并解锁。')
    try:
        result=h6link.run(True)[0]
        print(result)
        if '收到 CarLife 版本匹配回应' in result:
            print('电脑已收到版本回应。请在手机上确认 6 / 6 和“已回复版本请求”。')
        else:
            print('请记录结果，检查手机上的各行状态，点“重新监听”后再测。')
    except h6link.Problem as error:
        print(error)
