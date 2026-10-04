<?php
// Temporary maintenance, never part of the ordinary deployment. Remove after use.
// Uses the existing managed database, not a second store. Internal path verified
// against YHub runtime source and live cleanup; recheck before reuse.
declare(strict_types=1);
header('Content-Type: application/json');header('Cache-Control: no-store');
$config=require __DIR__.'/config.php';
if($_SERVER['REQUEST_METHOD']!=='POST'||!hash_equals('Bearer '.$config['token'],$_SERVER['HTTP_AUTHORIZATION']??'')){http_response_code(403);echo '{}';exit;}
$body=json_decode(file_get_contents('php://input',false,null,0,4096),true);$emails=$body['emails']??[];
if(!is_array($emails)||count($emails)>10){http_response_code(422);exit;}
foreach($emails as $email)if(!is_string($email)||!preg_match('/^pressure-test-[a-f0-9-]{36}@example\.invalid$/D',$email)){http_response_code(422);exit;}
try {
    $path='/runtime/database/database.sqlite';
    if(!is_file($path))throw new RuntimeException('No managed database');
    $pdo=new PDO('sqlite:'.$path);$pdo->setAttribute(PDO::ATTR_ERRMODE,PDO::ERRMODE_EXCEPTION);$pdo->exec('PRAGMA foreign_keys=ON');$pdo->exec('PRAGMA busy_timeout=5000');
    $pdo->beginTransaction();$deleted=0;
    $find=$pdo->prepare('SELECT id FROM _users WHERE email=?');$tokens=$pdo->prepare('DELETE FROM _user_tokens WHERE user_id=?');$del=$pdo->prepare('DELETE FROM _users WHERE id=?');
    foreach($emails as $email){$find->execute([$email]);$id=$find->fetchColumn();if($id!==false){$tokens->execute([$id]);$del->execute([$id]);$deleted+=$del->rowCount();}}
    $pdo->commit();echo json_encode(['deletedTestUsers'=>$deleted]);
}catch(Throwable){http_response_code(503);echo json_encode(['error'=>'maintenance_unavailable']);}
